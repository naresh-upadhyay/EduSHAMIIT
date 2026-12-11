"""
Comprehensive End-to-End Test Suite for:
  1. Unified Student Fee Portal (/api/student/fees) synced with Admin Student Fee Management
  2. Student Self-Pay (/api/student/fees/pay) + Legacy /api/payments/pay-direct & pay-bulk
  3. Dynamic UPI QR Intent + Submit UTR from Student Portal -> Admin Verification Workflow
  4. Admin Payments Registry & 360 Drawer Integration (/api/v1/payment-management/student-fees/*)
  5. Advance Credit Settlement & Ownership / Security Guards
  6. Database State Consistency & Full Cleanup
"""
import asyncio
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid
from datetime import date, timedelta

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from jose import jwt
from app.services.db_pool import exec_sql


INSTITUTE_ID = "11111111-1111-1111-1111-111111111111"
BASE_URL = "http://127.0.0.1:8000"


def _make_token(row: dict) -> str:
    secret = os.environ.get("SUPABASE_JWT_SECRET") or os.environ.get("JWT_SECRET")
    assert secret, "Missing JWT secret"
    now = int(time.time())
    return jwt.encode(
        {
            "sub": str(row["id"]),
            "email": row["email"],
            "role": row["role"],
            "institute_id": str(row["institute_id"]),
            "full_name": row.get("full_name") or "",
            "aud": "authenticated",
            "iat": now,
            "exp": now + 3600,
        },
        secret,
        algorithm="HS256",
    )


def _http(method: str, path: str, token: str, body=None):
    url = f"{BASE_URL}{path}"
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {token}", "X-Institute-Id": INSTITUTE_ID}
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return resp.status, json.loads(resp.read())
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try:
            parsed = json.loads(raw)
        except Exception:
            parsed = {"detail": raw}
        return e.code, parsed


async def run_tests():
    admin_row = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name FROM profiles WHERE institute_id = %s AND role IN ('super_admin', 'admin') ORDER BY (role='super_admin') DESC LIMIT 1",
            (INSTITUTE_ID,),
        )
    )[0]
    student_row = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name FROM profiles WHERE institute_id = %s AND email = %s LIMIT 1",
            (INSTITUTE_ID, "naresh@demo.institute.com"),
        )
    )[0]
    other_student = (
        await exec_sql(
            "SELECT id, email, role, institute_id, full_name FROM profiles WHERE institute_id = %s AND role = 'student' AND id <> %s LIMIT 1",
            (INSTITUTE_ID, student_row["id"]),
        )
    )[0]

    admin_tok = _make_token(admin_row)
    stu_tok = _make_token(student_row)
    other_tok = _make_token(other_student)
    stu_id = str(student_row["id"])

    created_inv_ids = []
    created_pay_refs = []
    created_intent_ids = []

    try:
        print("1. Testing Student Portal GET /api/student/fees (Real Sync with Admin Tables)...")
        st, portal = _http("GET", "/api/student/fees", stu_tok)
        assert st == 200 and portal["success"], portal
        pdata = portal["data"]
        assert pdata["summary"]["invoices_count"] >= 20, pdata["summary"]
        assert pdata["applicable_fee_structure"].get("success") is True
        assert len(pdata["category_breakdown"]) >= 1
        print(
            f"   PASS: Portal loaded {pdata['summary']['invoices_count']} invoices | Billed={pdata['summary']['total_billed']} | Paid={pdata['summary']['total_paid']} | Balance={pdata['summary']['balance_amount']}"
        )

        print("2. Testing Filters on Student Portal (academic_year, status, fee_type, search)...")
        st, f1 = _http("GET", "/api/student/fees?status=Overdue&academic_year=2026%20-%202027", stu_tok)
        assert st == 200 and f1["success"]
        for inv in f1["data"]["invoices"]:
            assert inv["effective_status"] == "Overdue", inv
        print(f"   PASS: Status=Overdue & Year filter returned {len(f1['data']['invoices'])} invoices")

        print("3. Testing Admin Generates 2 Test Invoices -> Immediate Visibility in Student Portal...")
        inv_payloads = [
            {
                "student_id": stu_id,
                "title": "E2E Robotics Workshop Fee",
                "fee_type": "Lab Fee",
                "fee_plan": "One-Time",
                "academic_year": "2026 - 2027",
                "due_date": (date.today() + timedelta(days=10)).isoformat(),
                "subtotal": 1200.0,
                "concession_amount": 0.0,
                "penalty_amount": 0.0,
                "notes": "E2E test invoice 1",
                "send_notification": False,
            },
            {
                "student_id": stu_id,
                "title": "E2E Annual Science Fair Fee",
                "fee_type": "Exam Fee",
                "fee_plan": "One-Time",
                "academic_year": "2026 - 2027",
                "due_date": (date.today() + timedelta(days=20)).isoformat(),
                "subtotal": 800.0,
                "concession_amount": 0.0,
                "penalty_amount": 0.0,
                "notes": "E2E test invoice 2",
                "send_notification": False,
            },
        ]
        for pl in inv_payloads:
            st, res = _http("POST", "/api/v1/payment-management/student-fees/invoices", admin_tok, pl)
            assert st in (200, 201) and res.get("success"), res
            if res.get("invoice_id"):
                created_inv_ids.append(res["invoice_id"])

        # Apply Concession (200) on inv1 & Penalty (50) on inv2 via Admin API
        st, _c = _http(
            "POST",
            "/api/v1/payment-management/student-fees/concessions",
            admin_tok,
            {"student_id": stu_id, "invoice_id": created_inv_ids[0], "concession_type": "E2E Merit Waiver", "amount": 200.0, "reason": "E2E Test"},
        )
        assert st in (200, 201), _c
        st, _p = _http(
            "POST",
            "/api/v1/payment-management/student-fees/penalties",
            admin_tok,
            {"student_id": stu_id, "invoice_id": created_inv_ids[1], "penalty_type": "E2E Lab Surcharge", "amount": 50.0, "reason": "E2E Test"},
        )
        assert st in (200, 201), _p

        st, portal2 = _http("GET", "/api/student/fees?search=E2E", stu_tok)
        assert st == 200
        test_invs = sorted(portal2["data"]["invoices"], key=lambda x: x["title"])
        assert len(test_invs) >= 2, test_invs
        inv1 = next(x for x in test_invs if "Robotics" in x["title"])
        inv2 = next(x for x in test_invs if "Science Fair" in x["title"])
        assert inv1["total_billed"] == 1000.0 and inv1["concession_amount"] == 200.0 and inv1["balance_amount"] == 1000.0, inv1
        assert inv2["total_billed"] == 850.0 and inv2["penalty_amount"] == 50.0 and inv2["balance_amount"] == 850.0, inv2
        print(f"   PASS: Student Portal immediately reflects Admin invoices ({inv1['invoice_number']}, {inv2['invoice_number']})")

        print("4. Testing Ownership Security Guard (Other student cannot settle Naresh invoice)...")
        st, sec_err = _http("POST", "/api/student/fees/settle-advance", other_tok, {"invoice_id": inv1["id"]})
        assert st == 403, (st, sec_err)
        print("   PASS: Other student blocked with 403 on unauthorized invoice settlement")

        print("5. Testing Validation Guard (Student cannot overpay beyond due balance)...")
        st, over_err = _http(
            "POST",
            "/api/student/fees/pay",
            stu_tok,
            {"invoice_ids": [inv1["id"]], "amount": 5000.0, "payment_method": "UPI"},
        )
        assert st == 400, (st, over_err)
        print("   PASS: Overpayment rejected cleanly with 400")

        print("6. Testing Student Self-Pay Partial Payment + FIFO Multi-Invoice Settlement...")
        tx_ref_1 = f"E2E-SELF-{uuid.uuid4().hex[:6].upper()}"
        created_pay_refs.append(tx_ref_1)
        st, p1 = _http(
            "POST",
            "/api/student/fees/pay",
            stu_tok,
            {
                "invoice_ids": [inv1["id"], inv2["id"]],
                "amount": 1200.0,
                "payment_method": "UPI",
                "transaction_reference": tx_ref_1,
                "remarks": "E2E Partial Multi-Invoice Self Pay",
                "submit_for_verification": False,
            },
        )
        assert st == 200 and p1["success"] and len(p1["receipts"]) == 2, (st, p1)
        assert p1["receipts"][0]["new_balance"] == 0.0
        assert p1["receipts"][1]["new_invoice_status"] == "Partial"
        assert p1["receipts"][1]["new_balance"] == 650.0
        print(f"   PASS: Multi-invoice FIFO payment issued {p1['receipt_number']} -> inv1 Paid, inv2 Partial (bal=650.0)")

        print("7. Testing Legacy Bridge POST /api/payments/pay-direct Syncs With Admin & Student Ledger...")
        st, leg = _http(
            "POST",
            "/api/payments/pay-direct",
            stu_tok,
            {
                "fee_id": inv2["id"],
                "amount": 150.0,
                "payment_method": "upi",
                "upi_id": "naresh@okaxis",
                "description": "E2E Legacy Direct Pay Bridge",
            },
        )
        assert st == 200 and leg["success"], (st, leg)
        created_pay_refs.append(leg["data"]["transaction_id"])

        st, portal3 = _http("GET", "/api/student/fees?search=E2E", stu_tok)
        inv2_after = next(x for x in portal3["data"]["invoices"] if x["id"] == inv2["id"])
        assert inv2_after["balance_amount"] == 500.0, inv2_after
        print("   PASS: Legacy /api/payments/pay-direct reconciled student_fee_invoices cleanly (inv2 balance now 500.0)")

        print("8. Testing Dynamic UPI QR Intent + Submit UTR + Admin Payments Registry Verification...")
        st, intent = _http(
            "POST",
            "/api/student/fees/payment-intents",
            stu_tok,
            {"invoice_id": inv2["id"], "amount": 500.0, "notes": "E2E UPI QR Test"},
        )
        assert st in (200, 201) and intent["success"], (st, intent)
        iid = intent["intent_id"]
        created_intent_ids.append(iid)
        created_pay_refs.append(intent["intent_reference"])

        utr_val = f"UTR{int(time.time())}"
        created_pay_refs.append(utr_val)
        st, utr_res = _http(
            "POST",
            f"/api/student/fees/payment-intents/{iid}/submit-utr",
            stu_tok,
            {"utr_number": utr_val},
        )
        assert st == 200 and utr_res["success"], (st, utr_res)

        # Admin checks Payments Registry with PENDING_VERIFICATION filter
        st, adm_pays = _http(
            "GET",
            f"/api/v1/payment-management/student-fees/payments-list?status=PENDING_VERIFICATION&search={utr_val}",
            admin_tok,
        )
        assert st == 200 and adm_pays["success"] and len(adm_pays["payments"]) == 1, (st, adm_pays)
        pending_pay = adm_pays["payments"][0]
        assert pending_pay["status"] == "PENDING_MANUAL_VERIFICATION"
        assert pending_pay["transaction_reference"] == utr_val

        # Also check Student Portal reflects waitingVerificationCount >= 1
        st, portal4 = _http("GET", "/api/student/fees", stu_tok)
        assert portal4["data"]["summary"]["waiting_verification_count"] >= 1

        # Admin Approves the UTR Payment!
        st, approve_res = _http(
            "PUT",
            f"/api/v1/payment-management/student-fees/payments/{pending_pay['id']}/status",
            admin_tok,
            {"status": "SUCCESS", "remarks": "E2E Admin Verified Bank UTR"},
        )
        assert st == 200 and approve_res["success"] and approve_res["new_status"] == "SUCCESS", (st, approve_res)

        # Verify Invoice 2 is now Paid/Overpaid (balance 0.0) and Payment Intent is PAID & Admin 360 Drawer matches!
        st, portal5 = _http("GET", "/api/student/fees?search=Science%20Fair", stu_tok)
        inv2_final = next(x for x in portal5["data"]["invoices"] if x["id"] == inv2["id"])
        assert inv2_final["balance_amount"] == 0.0, inv2_final

        st, adm_detail = _http("GET", f"/api/v1/payment-management/student-fees/students/{stu_id}", admin_tok)
        assert st == 200 and adm_detail["success"]
        adm_pays_for_inv2 = [p for p in adm_detail["detail"]["payments"] if p.get("transaction_reference") == utr_val]
        assert len(adm_pays_for_inv2) == 1 and adm_pays_for_inv2[0]["status"] == "SUCCESS"
        print("   PASS: Student QR -> UTR Submit -> Admin PENDING_VERIFICATION Queue -> Admin Approve -> Student & Admin Ledgers 100% Synced!")

        print("9. Cleaning up E2E Test Artifacts...")
    finally:
        if created_intent_ids:
            await exec_sql("DELETE FROM payment_manual_reviews WHERE intent_id = ANY(%s::UUID[])", (created_intent_ids,), fetch=False)
            await exec_sql("DELETE FROM payment_intents WHERE id = ANY(%s::UUID[])", (created_intent_ids,), fetch=False)
        if created_pay_refs:
            await exec_sql("DELETE FROM student_fee_payments WHERE transaction_reference = ANY(%s)", (created_pay_refs,), fetch=False)
        if created_inv_ids:
            await exec_sql("DELETE FROM student_fee_concessions WHERE invoice_id = ANY(%s::UUID[])", (created_inv_ids,), fetch=False)
            await exec_sql("DELETE FROM student_fee_penalties WHERE invoice_id = ANY(%s::UUID[])", (created_inv_ids,), fetch=False)
            await exec_sql("DELETE FROM student_fee_audit_logs WHERE student_id = %s::UUID AND (description ILIKE %s OR description ILIKE %s OR entity_id = ANY(%s::UUID[]))", (stu_id, "%E2E%", "%UTR%", created_inv_ids), fetch=False)
            await exec_sql("DELETE FROM student_fee_payments WHERE invoice_id = ANY(%s::UUID[])", (created_inv_ids,), fetch=False)
            await exec_sql("DELETE FROM student_fee_invoices WHERE id = ANY(%s::UUID[])", (created_inv_ids,), fetch=False)
        print("   Cleanup complete.")

    print("\nALL STUDENT FEES PORTAL & ADMIN INTEGRATION E2E TESTS PASSED!")


if __name__ == "__main__":
    asyncio.run(run_tests())
