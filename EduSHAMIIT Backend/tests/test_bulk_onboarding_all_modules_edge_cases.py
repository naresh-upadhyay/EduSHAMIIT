"""
Comprehensive End-to-End & Edge-Case Test Suite for:
  1. User Management Bulk Upload / Download / Template (.csv & .xlsx)
  2. Student Fees Bulk Upload / Download / Template
  3. Staff Salary Bulk Upload / Download / Template
  4. Library Books Bulk Upload / Download / Template
  5. Attendance (Student & Staff) Bulk Upload / Download / Template
  6. Inventory (Items & Stores) Bulk Upload / Download / Template
  7. Campus Management (Buildings, Floors, Rooms, Facilities) Bulk Upload / Download / Template
  8. Unified Institute Onboarding Suite (onboard-complete + multi-sheet workbook)
  9. Strict Institute Tagging & Cross-Tenant Isolation (IDOR protection)
"""
import io
import os
import sys
import uuid
from datetime import date, datetime, timedelta, timezone

import httpx
import psycopg2
try:
    import pytest
except ImportError:
    class _DummyPytest:
        @staticmethod
        def fixture(*args, **kwargs):
            return lambda fn: fn
    pytest = _DummyPytest()
from jose import jwt
from openpyxl import load_workbook

# Ensure backend app imports work when run inside container or host
for _cand in ("/app", os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "backend"))):
    if os.path.isdir(_cand) and _cand not in sys.path:
        sys.path.insert(0, _cand)

from app.services.bulk_spreadsheet import build_xlsx_bytes

API_BASE = os.environ.get("API_BASE_URL", "http://localhost:8000")
DB_URL = os.environ.get("DATABASE_URL", "postgresql://postgres:eduSHAMIIT2026_pg@db:5432/postgres")
JWT_SECRET = os.environ.get("SUPABASE_JWT_SECRET", "super-secret-jwt-token-with-at-least-32-characters-long")
SUPABASE_URL = os.environ.get("SUPABASE_URL", "http://kong:8000")
SERVICE_KEY = os.environ.get(
    "SERVICE_ROLE_KEY",
    "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIiwiaXNzIjoic3VwYWJhc2UiLCJpYXQiOjE2MDAwMDAwMDAsImV4cCI6MjAwMDAwMDAwMH0.FFGoBzCoT3bR0JMmOUFOOtvvZjGhMG1jN3sWeoM8l6w",
)

INSTITUTE_A = "11111111-1111-1111-1111-111111111111"
INSTITUTE_B = "22222222-2222-2222-2222-222222222222"
ADMIN_A_ID = "cdfdbae0-b7f9-4a38-b5c7-bb42ddc9b45e"  # admin@institute.com (Institute A)
SUPER_ADMIN_ID = "5198c4b0-f1cb-45db-9649-41688d0438ba"  # King Doe (institute_id = Institute A)


def make_token(user_id: str, role: str, institute_id: str, email: str) -> str:
    payload = {
        "sub": user_id,
        "role": role,
        "institute_id": institute_id,
        "email": email,
        "exp": datetime.now(timezone.utc) + timedelta(hours=2),
    }
    return jwt.encode(payload, JWT_SECRET, algorithm="HS256")


ADMIN_TOKEN = make_token(ADMIN_A_ID, "admin", INSTITUTE_A, "admin@institute.com")
SUPER_TOKEN = make_token(SUPER_ADMIN_ID, "super_admin", INSTITUTE_A, "mathematicsking888@gmail.com")
TEACHER_TOKEN = make_token("20000000-0000-0000-0000-000000000001", "teacher", INSTITUTE_A, "ramesh@shamiit.com")


def auth_headers(token: str, extra: dict = None) -> dict:
    h = {"Authorization": f"Bearer {token}"}
    if extra:
        h.update(extra)
    return h


def db_query(sql: str, params: tuple = ()):
    conn = psycopg2.connect(DB_URL)
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            if cur.description:
                rows = cur.fetchall()
                conn.commit()
                return rows
            conn.commit()
            return []
    finally:
        conn.close()


@pytest.fixture(scope="module")
def cleanup_registry():
    created_auth_users = []
    created_institutes = []
    created_books_isbn = []
    created_skus = []
    created_stores = []
    created_buildings = []
    created_facilities = []
    created_fee_names = []
    created_acad_classes = []
    created_acad_subjects = []
    created_vehicles = []
    created_routes = []
    created_hostels = []
    try:
        yield {
            "auth_users": created_auth_users,
            "institutes": created_institutes,
            "isbns": created_books_isbn,
            "skus": created_skus,
            "stores": created_stores,
            "buildings": created_buildings,
            "facilities": created_facilities,
            "fee_names": created_fee_names,
            "acad_classes": created_acad_classes,
            "acad_subjects": created_acad_subjects,
            "vehicles": created_vehicles,
            "routes": created_routes,
            "hostels": created_hostels,
        }
    finally:
        # Teardown created entities
        for hb in created_hostels:
            db_query("DELETE FROM public.hostel_beds WHERE building_id IN (SELECT id FROM public.hostel_buildings WHERE code = %s);", (hb,))
            db_query("DELETE FROM public.hostel_rooms WHERE building_id IN (SELECT id FROM public.hostel_buildings WHERE code = %s);", (hb,))
            db_query("DELETE FROM public.hostel_floors WHERE building_id IN (SELECT id FROM public.hostel_buildings WHERE code = %s);", (hb,))
            db_query("DELETE FROM public.hostel_buildings WHERE code = %s;", (hb,))
        for rc in created_routes:
            db_query("DELETE FROM public.transport_route_stops WHERE route_id IN (SELECT id FROM public.transport_routes WHERE route_code = %s);", (rc,))
            db_query("DELETE FROM public.transport_routes WHERE route_code = %s;", (rc,))
        for vn in created_vehicles:
            db_query("DELETE FROM public.vehicles WHERE vehicle_no = %s;", (vn,))
        for subc in created_acad_subjects:
            db_query("DELETE FROM public.academic_subjects WHERE code = %s;", (subc,))
        for clsc in created_acad_classes:
            db_query("DELETE FROM public.academic_sections WHERE class_id IN (SELECT id FROM public.academic_classes WHERE code = %s);", (clsc,))
            db_query("DELETE FROM public.academic_classes WHERE code = %s;", (clsc,))
        for fn in created_fee_names:
            db_query("DELETE FROM public.student_fee_structures WHERE fee_name = %s;", (fn,))
        for fc in created_facilities:
            db_query("DELETE FROM public.campus_facilities WHERE code = %s;", (fc,))
        for bc in created_buildings:
            db_query("DELETE FROM public.rooms WHERE building_id IN (SELECT id FROM public.buildings WHERE code = %s);", (bc,))
            db_query("DELETE FROM public.building_floors WHERE building_id IN (SELECT id FROM public.buildings WHERE code = %s);", (bc,))
            db_query("DELETE FROM public.buildings WHERE code = %s;", (bc,))
        for sku in created_skus:
            db_query("DELETE FROM public.inventory_stock_movements WHERE item_id IN (SELECT id FROM public.inventory_items WHERE sku = %s);", (sku,))
            db_query("DELETE FROM public.inventory_stock_balances WHERE item_id IN (SELECT id FROM public.inventory_items WHERE sku = %s);", (sku,))
            db_query("DELETE FROM public.inventory_items WHERE sku = %s;", (sku,))
        for sc in created_stores:
            db_query("DELETE FROM public.inventory_stores WHERE store_code = %s;", (sc,))
        for isbn in created_books_isbn:
            db_query("DELETE FROM public.library_book_copies WHERE book_id IN (SELECT id FROM public.library_books WHERE isbn13 = %s);", (isbn,))
            db_query("DELETE FROM public.library_books WHERE isbn13 = %s;", (isbn,))
        for sid in created_institutes:
            db_query("DELETE FROM public.hostel_beds WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.hostel_rooms WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.hostel_floors WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.hostel_buildings WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.transport_route_stops WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.transport_routes WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.vehicles WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.academic_sections WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.academic_classes WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.academic_subjects WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.attendance_daily_records WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.attendance_staff_records WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.staff_salary_payouts WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.staff_salary_structures WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.student_fee_invoices WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.student_fee_structures WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.library_members WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.library_book_copies WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.library_books WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.inventory_stock_movements WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.inventory_stock_balances WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.inventory_items WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.inventory_stores WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.campus_facilities WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.rooms WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.building_floors WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.buildings WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.institute_mail_subscriptions WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.profiles WHERE institute_id = %s;", (sid,))
            db_query("DELETE FROM public.institutes WHERE id = %s;", (sid,))
        for email in created_auth_users:
            rows = db_query("SELECT id FROM auth.users WHERE LOWER(email) = LOWER(%s);", (email,))
            for (uid,) in rows:
                db_query("DELETE FROM public.attendance_daily_records WHERE student_id = %s;", (uid,))
                db_query("DELETE FROM public.attendance_staff_records WHERE employee_id = %s;", (uid,))
                db_query("DELETE FROM public.staff_salary_payouts WHERE staff_id = %s;", (uid,))
                db_query("DELETE FROM public.staff_salary_structures WHERE staff_id = %s;", (uid,))
                db_query("DELETE FROM public.student_fee_invoices WHERE student_id = %s;", (uid,))
                db_query("DELETE FROM public.library_book_copies WHERE created_by = %s;", (uid,))
                db_query("DELETE FROM public.library_books WHERE created_by = %s;", (uid,))
                db_query("DELETE FROM public.profiles WHERE id = %s;", (uid,))
                try:
                    httpx.delete(
                        f"{SUPABASE_URL}/auth/v1/admin/users/{uid}",
                        headers={"apikey": SERVICE_KEY, "Authorization": f"Bearer {SERVICE_KEY}"},
                        timeout=5.0,
                    )
                except Exception:
                    pass


# ============================================================================
# 1. AUTH & CROSS-TENANT SECURITY EDGE CASES
# ============================================================================

def test_unauthenticated_access_rejected():
    r = httpx.get(f"{API_BASE}/api/auth/users/template?format=csv", timeout=10)
    assert r.status_code == 401
    r2 = httpx.get(f"{API_BASE}/api/payment-management/student-fees/template?format=csv", timeout=10)
    assert r2.status_code == 401


def test_cross_tenant_idor_blocked_for_institute_admin():
    # Admin of Institute A attempts to tag or access Institute B via X-Institute-Id header or form field
    r = httpx.get(
        f"{API_BASE}/api/inventory/template?format=csv",
        headers=auth_headers(ADMIN_TOKEN, {"X-Institute-Id": INSTITUTE_B}),
        timeout=10,
    )
    assert r.status_code == 403

    r2 = httpx.post(
        f"{API_BASE}/api/auth/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"institute_id": INSTITUTE_B, "role": "student", "users": []},
        timeout=10,
    )
    assert r2.status_code == 403


def test_malformed_institute_id_rejected():
    r = httpx.get(
        f"{API_BASE}/api/campus/template?format=csv",
        headers=auth_headers(SUPER_TOKEN, {"X-Institute-Id": "not-a-uuid"}),
        timeout=10,
    )
    assert r.status_code == 400


def test_my_institute_returns_logged_in_institute():
    r = httpx.get(f"{API_BASE}/api/auth/my-institute", headers=auth_headers(ADMIN_TOKEN), timeout=10)
    assert r.status_code == 200
    data = r.json()["data"]
    assert data["id"] == INSTITUTE_A


# ============================================================================
# 2. USER MANAGEMENT BULK UPLOAD / DOWNLOAD / TEMPLATE EDGE CASES
# ============================================================================

def test_user_templates_and_exports_csv_xlsx():
    for fmt in ("csv", "xlsx"):
        r = httpx.get(f"{API_BASE}/api/auth/users/template?format={fmt}", headers=auth_headers(ADMIN_TOKEN), timeout=15)
        assert r.status_code == 200
        assert len(r.content) > 50
        if fmt == "xlsx":
            assert r.content[:2] == b"PK"
            wb = load_workbook(io.BytesIO(r.content))
            assert "Users_Template" in wb.sheetnames
            assert "Instructions" in wb.sheetnames

        exp = httpx.get(f"{API_BASE}/api/auth/users/export?format={fmt}", headers=auth_headers(ADMIN_TOKEN), timeout=20)
        assert exp.status_code == 200
        assert len(exp.content) > 50


def test_user_bulk_upload_edge_cases_and_institute_tagging(cleanup_registry):
    tag = uuid.uuid4().hex[:6]
    e1 = f"bulk_stu_{tag}@test.edu"
    e2 = f"bulk_tea_{tag}@test.edu"
    e_inj = f"inj_{tag}@test.edu"
    cleanup_registry["auth_users"].extend([e1, e2, e_inj])

    # Mix valid rows + bad email + short password + unknown role + duplicate email in same file + bad gender + formula injection name
    csv_content = (
        "\ufeffFull Name,Email,Phone,Password,Role,Class,Department,Gender,Status\n"
        f"Valid Student,{e1},9876543210,Strong@123,student,10A,Science,male,Active\n"
        f"Valid Teacher,{e2},9876543211,Strong@123,teacher,,Teaching,Female,Active\n"
        f"=CMD('calc'),{e_inj},9876543212,Strong@123,student,10B,Science,Other,Active\n"
        f"Dup In Batch,{e1},9876543213,Strong@123,student,10A,Science,Male,Active\n"
        "Bad Email,not-an-email,9876543214,Strong@123,student,10A,Science,Male,Active\n"
        f"Short Pass,short_{tag}@test.edu,9876543215,123,student,10A,Science,Male,Active\n"
        f"Bad Role,badrole_{tag}@test.edu,9876543216,Strong@123,wizard_king,10A,Science,Male,Active\n"
        f"Bad Gender,badgen_{tag}@test.edu,9876543217,Strong@123,student,10A,Science,Alien,Active\n"
    ).encode("utf-8")

    # 1. PREVIEW mode: validates without writing to DB
    prev = httpx.post(
        f"{API_BASE}/api/auth/bulk-import/upload",
        headers=auth_headers(ADMIN_TOKEN),
        data={"mode": "PREVIEW", "role": "student"},
        files={"file": ("users.csv", csv_content, "text/csv")},
        timeout=30,
    )
    assert prev.status_code == 200, prev.text
    pjson = prev.json()
    assert pjson["mode"] == "PREVIEW"
    assert pjson["institute_id"] == INSTITUTE_A
    assert pjson["summary"]["valid_count"] == 3
    assert pjson["failed"] == 5
    # Verify nothing inserted during PREVIEW
    assert db_query("SELECT id FROM public.profiles WHERE email = %s;", (e1,)) == []

    # 2. Non-super_admin cannot import super_admin role
    sa_try = httpx.post(
        f"{API_BASE}/api/auth/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"role": "super_admin", "mode": "COMMIT", "users": [{"full_name": "Evil", "email": f"evil_{tag}@test.edu", "password": "Password@123"}]},
        timeout=15,
    )
    assert sa_try.status_code == 200
    assert sa_try.json()["imported"] == 0
    assert sa_try.json()["failed"] == 1

    # 3. COMMIT mode via Super Admin WITHOUT explicit institute_id -> auto-tagged to Super Admin's logged-in institute (INSTITUTE_A)
    comm = httpx.post(
        f"{API_BASE}/api/auth/bulk-import/upload",
        headers=auth_headers(SUPER_TOKEN),
        data={"mode": "COMMIT", "role": "student"},
        files={"file": ("users.csv", csv_content, "text/csv")},
        timeout=45,
    )
    assert comm.status_code == 200, comm.text
    cjson = comm.json()
    assert cjson["institute_id"] == INSTITUTE_A
    assert cjson["imported"] == 3
    assert cjson["failed"] == 5

    # Verify DB records are tagged to INSTITUTE_A and gender normalized
    rows = db_query("SELECT email, institute_id, role, gender FROM public.profiles WHERE email IN (%s, %s);", (e1, e2))
    assert len(rows) == 2
    for em, sid, rl, gen in rows:
        assert str(sid) == INSTITUTE_A
        if em == e1:
            assert rl == "student"
            assert gen == "Male"
        else:
            assert rl == "teacher"

    # 4. Verify CSV export neutralizes formula injection (=CMD)
    exp = httpx.get(
        f"{API_BASE}/api/auth/users/export?format=csv&q={tag}",
        headers=auth_headers(ADMIN_TOKEN),
        timeout=20,
    )
    assert exp.status_code == 200
    assert "'=CMD('calc')" in exp.text

    # 5. Empty / corrupt file edge cases
    empty_r = httpx.post(
        f"{API_BASE}/api/auth/bulk-import/upload",
        headers=auth_headers(ADMIN_TOKEN),
        data={"mode": "PREVIEW"},
        files={"file": ("empty.csv", b"", "text/csv")},
        timeout=15,
    )
    assert empty_r.status_code == 400

    bad_ext = httpx.post(
        f"{API_BASE}/api/auth/bulk-import/upload",
        headers=auth_headers(ADMIN_TOKEN),
        data={"mode": "PREVIEW"},
        files={"file": ("malware.exe", b"MZ...", "application/octet-stream")},
        timeout=15,
    )
    assert bad_ext.status_code == 400


# ============================================================================
# 3. STUDENT FEES & STAFF SALARY EDGE CASES
# ============================================================================

def test_student_fees_and_staff_salary_bulk_flows(cleanup_registry):
    tag = uuid.uuid4().hex[:6]
    fee_name = f"QA Robotics Fee {tag}"
    cleanup_registry["fee_names"].append(fee_name)

    # Templates & Exports
    for ep in [
        "/api/payment-management/student-fees/template?entity=structures&format=xlsx",
        "/api/payment-management/student-fees/template?entity=invoices&format=csv",
        "/api/payment-management/student-fees/export?entity=structures&format=xlsx",
        "/api/payment-management/staff-salary/template?entity=structures&format=xlsx",
        "/api/payment-management/staff-salary/template?entity=payouts&format=csv",
        "/api/payment-management/staff-salary/export?entity=roster&format=xlsx",
    ]:
        r = httpx.get(f"{API_BASE}{ep}", headers=auth_headers(ADMIN_TOKEN), timeout=20)
        assert r.status_code == 200, f"Failed {ep}: {r.text}"

    # Upload Fee Structures via XLSX (1 valid, 1 negative amount)
    xlsx_bytes = build_xlsx_bytes([
        {
            "name": "Fee_Structures",
            "headers": ["Fee Name", "Fee Type", "Class Grade", "Section Name", "Frequency Type", "Billing Cycle", "Amount", "Due Day", "Academic Year"],
            "rows": [
                [fee_name, "Lab", "10", "All Sections", "Monthly", "Monthly", 1800, 10, "2026 - 2027"],
                [f"Invalid {tag}", "Lab", "10", "All Sections", "Monthly", "Monthly", -500, 45, "2026 - 2027"],
            ],
        }
    ])
    res = httpx.post(
        f"{API_BASE}/api/payment-management/student-fees/bulk-import/upload",
        headers=auth_headers(ADMIN_TOKEN),
        data={"entity": "structures", "mode": "COMMIT"},
        files={"file": ("fees.xlsx", xlsx_bytes, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")},
        timeout=20,
    )
    assert res.status_code == 200, res.text
    rj = res.json()
    assert rj["institute_id"] == INSTITUTE_A
    assert rj["imported"] == 1
    assert rj["failed"] == 1
    db_fee = db_query("SELECT institute_id FROM public.student_fee_structures WHERE fee_name = %s;", (fee_name,))
    assert len(db_fee) == 1 and str(db_fee[0][0]) == INSTITUTE_A

    # Invoices: reject student not belonging to INSTITUTE_A
    inv_res = httpx.post(
        f"{API_BASE}/api/payment-management/student-fees/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={
            "entity": "invoices",
            "mode": "COMMIT",
            "rows": [
                {"student_email": "nonexistent_other_institute@test.edu", "amount": 1000, "due_date": "2026-09-01"},
                {"student_email": "aarav@shamiit.com", "amount": -10, "due_date": "bad-date"},
            ],
        },
        timeout=20,
    )
    assert inv_res.status_code == 200
    assert inv_res.json()["imported"] == 0
    assert inv_res.json()["failed"] == 2

    # Staff Salary Structures: reject student email & negative pay; accept valid Institute A teacher in PREVIEW
    sal_res = httpx.post(
        f"{API_BASE}/api/payment-management/staff-salary/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={
            "entity": "structures",
            "mode": "PREVIEW",
            "rows": [
                {"staff_email": "ramesh@shamiit.com", "basic_pay": 50000, "hra": 20000},
                {"staff_email": "aarav@shamiit.com", "basic_pay": 20000},  # student rejected!
                {"staff_email": "priya@shamiit.com", "basic_pay": -1000},  # negative pay rejected!
            ],
        },
        timeout=20,
    )
    assert sal_res.status_code == 200
    sj = sal_res.json()
    assert sj["summary"]["valid_count"] == 1
    assert sj["failed"] == 2


# ============================================================================
# 4. LIBRARY BOOKS, ATTENDANCE, INVENTORY, CAMPUS EDGE CASES
# ============================================================================

def test_library_books_bulk_edge_cases(cleanup_registry):
    tag = uuid.uuid4().hex[:6]
    isbn_ok = f"978-999-{tag}"
    cleanup_registry["isbns"].append(isbn_ok)

    tpl = httpx.get(f"{API_BASE}/api/library/books/template?format=xlsx", headers=auth_headers(ADMIN_TOKEN), timeout=15)
    assert tpl.status_code == 200 and tpl.content[:2] == b"PK"

    exp = httpx.get(f"{API_BASE}/api/library/books/export?format=xlsx", headers=auth_headers(ADMIN_TOKEN), timeout=20)
    assert exp.status_code == 200 and exp.content[:2] == b"PK"

    csv_books = (
        "Title,Author,Category,ISBN13,Year,Copies,Rack,Shelf,Price,Supplier\n"
        f"QA Quantum Mechanics {tag},Dr. H. Verma,Science,{isbn_ok},2023,2,Rack A,Shelf 1,450,Test Supplier\n"
        f"Dup ISBN {tag},Dr. H. Verma,Science,{isbn_ok},2023,1,Rack A,Shelf 1,100,Test\n"
        f"Bad Copies {tag},Author X,Science,978-111-{tag},2023,abc,Rack A,Shelf 1,100,Test\n"
        ",Missing Title,Science,,2023,1,Rack A,Shelf 1,100,Test\n"
    ).encode("utf-8")

    res = httpx.post(
        f"{API_BASE}/api/library/books/import/upload",
        headers=auth_headers(ADMIN_TOKEN),
        data={"mode": "COMMIT"},
        files={"file": ("books.csv", csv_books, "text/csv")},
        timeout=25,
    )
    assert res.status_code == 200, res.text
    rj = res.json()
    assert rj["institute_id"] == INSTITUTE_A
    assert rj["imported"] == 1
    assert rj["failed"] == 3
    db_b = db_query("SELECT institute_id, total_copies FROM public.library_books WHERE isbn13 = %s;", (isbn_ok,))
    assert len(db_b) == 1 and str(db_b[0][0]) == INSTITUTE_A and db_b[0][1] == 2


def test_attendance_inventory_campus_bulk_edge_cases(cleanup_registry):
    tag = uuid.uuid4().hex[:5].upper()
    store_code = f"STR-{tag}"
    sku = f"SKU-{tag}"
    bld_code = f"B{tag}"
    fac_code = f"FAC-{tag}"
    cleanup_registry["stores"].append(store_code)
    cleanup_registry["skus"].append(sku)
    cleanup_registry["buildings"].append(bld_code)
    cleanup_registry["facilities"].append(fac_code)

    # Attendance templates & exports + invalid status check
    for ep in [
        "/api/attendance/template?entity=student&format=xlsx",
        "/api/attendance/template?entity=staff&format=csv",
        "/api/attendance/export/all?entity=student&format=xlsx",
        "/api/attendance/export/all?entity=staff&format=csv",
    ]:
        r = httpx.get(f"{API_BASE}{ep}", headers=auth_headers(ADMIN_TOKEN), timeout=20)
        assert r.status_code == 200, f"Failed {ep}: {r.text}"

    att_res = httpx.post(
        f"{API_BASE}/api/attendance/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={
            "entity": "student",
            "mode": "COMMIT",
            "rows": [
                {"student_email": "aarav@shamiit.com", "attendance_date": date.today().isoformat(), "status": "PRESENT", "remarks": "QA OK"},
                {"student_email": "aarav@shamiit.com", "attendance_date": date.today().isoformat(), "status": "SLEEPING"},
                {"student_email": "ghost@other-institute.com", "attendance_date": date.today().isoformat(), "status": "PRESENT"},
            ],
        },
        timeout=20,
    )
    assert att_res.status_code == 200, att_res.text
    assert att_res.json()["imported"] == 1
    assert att_res.json()["failed"] == 2

    # Inventory store + item with initial_stock
    st_res = httpx.post(
        f"{API_BASE}/api/inventory/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={
            "entity": "stores",
            "mode": "COMMIT",
            "rows": [
                {"store_code": store_code, "store_name": f"QA Store {tag}", "location": "Block A"},
                {"store_code": store_code, "store_name": "Duplicate Code"},
            ],
        },
        timeout=20,
    )
    assert st_res.status_code == 200, st_res.text
    assert st_res.json()["imported"] == 1
    assert st_res.json()["failed"] == 1

    it_res = httpx.post(
        f"{API_BASE}/api/inventory/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={
            "entity": "items",
            "mode": "COMMIT",
            "rows": [
                {"sku": sku, "item_name": f"QA Item {tag}", "category": "Stationery", "unit": "Pcs", "purchase_price": 50, "selling_price": 60, "min_stock": 5, "max_stock": 100, "initial_stock": 25, "store_code": store_code},
                {"sku": f"BAD-{tag}", "item_name": "Invalid Stock Range", "min_stock": 500, "max_stock": 10},
            ],
        },
        timeout=20,
    )
    assert it_res.status_code == 200, it_res.text
    assert it_res.json()["imported"] == 1
    assert it_res.json()["failed"] == 1

    # Campus Buildings -> Floors -> Rooms -> Facilities
    bld_res = httpx.post(
        f"{API_BASE}/api/campus/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "buildings", "mode": "COMMIT", "rows": [{"building_code": bld_code, "building_name": f"QA Block {tag}", "total_floors": 2}]},
        timeout=20,
    )
    assert bld_res.status_code == 200 and bld_res.json()["imported"] == 1

    flr_res = httpx.post(
        f"{API_BASE}/api/campus/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={
            "entity": "floors",
            "mode": "COMMIT",
            "rows": [
                {"building_code": bld_code, "floor_code": "G", "floor_name": "Ground", "floor_level": 0},
                {"building_code": "NO_SUCH_BLD", "floor_code": "F1", "floor_name": "Missing Bldg", "floor_level": 1},
            ],
        },
        timeout=20,
    )
    assert flr_res.status_code == 200
    assert flr_res.json()["imported"] == 1
    assert flr_res.json()["failed"] == 1

    rm_res = httpx.post(
        f"{API_BASE}/api/campus/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "rooms", "mode": "COMMIT", "rows": [{"building_code": bld_code, "floor_code": "G", "room_number": f"G{tag}", "room_name": "QA Classroom", "capacity": 40}]},
        timeout=20,
    )
    assert rm_res.status_code == 200 and rm_res.json()["imported"] == 1

    fac_res = httpx.post(
        f"{API_BASE}/api/campus/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "facilities", "mode": "COMMIT", "rows": [{"facility_code": fac_code, "facility_name": f"QA Auditorium {tag}", "building_code": bld_code, "floor_code": "G", "capacity": 300}]},
        timeout=20,
    )
    assert fac_res.status_code == 200 and fac_res.json()["imported"] == 1


# ============================================================================
# 5. ONE-STOP INSTITUTE ONBOARDING SUITE (END-TO-END)
# ============================================================================

def test_one_stop_institute_onboarding_complete_and_workbook(cleanup_registry):
    tag = uuid.uuid4().hex[:6]
    inst_name = f"QA New Horizon College {tag}"
    admin_email = f"principal_{tag}@newhorizon.edu"
    stu_email = f"student1_{tag}@newhorizon.edu"
    tea_email = f"teacher1_{tag}@newhorizon.edu"
    cleanup_registry["auth_users"].extend([admin_email, stu_email, tea_email])

    # 1. Master template download
    tpl = httpx.get(f"{API_BASE}/api/admin/institutes/onboarding-template", headers=auth_headers(SUPER_TOKEN), timeout=20)
    assert tpl.status_code == 200 and tpl.content[:2] == b"PK"
    wb = load_workbook(io.BytesIO(tpl.content))
    for expected_sheet in ("Instructions", "Users", "Campus_Buildings", "Campus_Floors", "Campus_Rooms", "Campus_Facilities", "Fee_Structures", "Salary_Structures", "Library_Books", "Inventory_Items", "Attendance"):
        assert expected_sheet in wb.sheetnames

    # 2. Non-super_admin cannot create a new institute
    forb = httpx.post(
        f"{API_BASE}/api/admin/institutes/onboard-complete",
        headers=auth_headers(TEACHER_TOKEN),
        json={"name": inst_name, "admin_full_name": "Test", "admin_email": admin_email, "admin_password": "Password@123"},
        timeout=15,
    )
    assert forb.status_code == 403

    # 3. Super Admin creates brand new Institute + Admin
    create_res = httpx.post(
        f"{API_BASE}/api/admin/institutes/onboard-complete",
        headers=auth_headers(SUPER_TOKEN),
        json={
            "name": inst_name,
            "institute_type": "College",
            "board": "UGC",
            "address": "Knowledge Park, Noida",
            "phone": "9876543210",
            "admin_full_name": "Dr. Principal QA",
            "admin_email": admin_email,
            "admin_password": "Password@123",
        },
        timeout=25,
    )
    assert create_res.status_code == 200, create_res.text
    new_institute_id = create_res.json()["data"]["institute_id"]
    cleanup_registry["institutes"].append(new_institute_id)

    # 4. Upload Master Multi-Sheet Workbook targeted to new_institute_id
    master_xlsx = build_xlsx_bytes([
        {
            "name": "Users",
            "headers": ["Full Name", "Email", "Phone", "Password", "Role", "Class", "Department", "Employee ID", "Admission Number"],
            "rows": [
                ["Student One", stu_email, "9800000001", "Welcome@123", "student", "B.Tech 1", "CSE", "", f"ADM-{tag}"],
                ["Teacher One", tea_email, "9800000002", "Welcome@123", "teacher", "", "CSE", f"EMP-{tag}", ""],
            ],
        },
        {
            "name": "Campus_Buildings",
            "headers": ["Building Code", "Building Name", "Building Type", "Total Floors"],
            "rows": [[f"NHB1", "Engineering Block", "Academic", 2]],
        },
        {
            "name": "Campus_Floors",
            "headers": ["Building Code", "Floor Code", "Floor Name", "Floor Level"],
            "rows": [["NHB1", "G", "Ground Floor", 0]],
        },
        {
            "name": "Campus_Rooms",
            "headers": ["Building Code", "Floor Code", "Room Number", "Room Name", "Room Type", "Capacity"],
            "rows": [["NHB1", "G", "101", "CS Lab 1", "Computer Lab", 60]],
        },
        {
            "name": "Campus_Facilities",
            "headers": ["Facility Code", "Facility Name", "Category", "Building Code", "Floor Code", "Capacity"],
            "rows": [["NHFAC1", "Innovation Auditorium", "Auditorium", "NHB1", "G", 400]],
        },
        {
            "name": "Academic_Classes",
            "headers": ["Class Name", "Code", "Stage", "Academic Year", "Display Order", "Status"],
            "rows": [["B.Tech 1", "BT1", "Higher Secondary", "2026-27", 1, "ACTIVE"]],
        },
        {
            "name": "Academic_Sections",
            "headers": ["Class", "Section Name", "Section Code", "Capacity", "Room Number", "Academic Year", "Status"],
            "rows": [["B.Tech 1", "Section A", "BT1A", 60, "101", "2026-27", "ACTIVE"]],
        },
        {
            "name": "Academic_Subjects",
            "headers": ["Subject Name", "Code", "Type", "Periods Per Week", "Is Optional", "Status"],
            "rows": [["Data Structures", f"DSA{tag.upper()}", "Core", 5, "false", "ACTIVE"]],
        },
        {
            "name": "Fee_Structures",
            "headers": ["Fee Name", "Fee Type", "Class Grade", "Amount"],
            "rows": [["Semester Tuition", "Tuition", "B.Tech 1", 45000]],
        },
        {
            "name": "Salary_Structures",
            "headers": ["Staff Email", "Basic Pay", "HRA"],
            "rows": [[tea_email, 60000, 24000]],
        },
        {
            "name": "Library_Books",
            "headers": ["Title", "Author", "ISBN13", "Copies"],
            "rows": [[f"Introduction to Algorithms {tag}", "CLRS", f"978-0262-{tag}", 3]],
        },
        {
            "name": "Inventory_Items",
            "headers": ["SKU", "Item Name", "Category", "Unit", "Purchase Price", "Initial Stock"],
            "rows": [[f"NHSKU-{tag}", "Raspberry Pi 5 Kit", "Lab Equipment", "Pcs", 7500, 15]],
        },
        {
            "name": "Transport_Vehicles",
            "headers": ["Vehicle No", "Bus Number", "Registration No", "Make Model", "Year", "Fuel Type", "Seating Capacity"],
            "rows": [[f"KA99-NH-{tag.upper()}", "BUS-NH1", f"KA99{tag.upper()}", "Tata Starbus", 2025, "Diesel", 48]],
        },
        {
            "name": "Bus_Routes",
            "headers": ["Route Code", "Route Name", "Area Zone", "Distance KM", "Vehicle No"],
            "rows": [[f"RTNH-{tag.upper()}", "Horizon Campus Express", "North Zone", 14.5, f"KA99-NH-{tag.upper()}"]],
        },
        {
            "name": "Hostel_Buildings",
            "headers": ["Hostel Code", "Hostel Name", "Gender Policy", "Total Floors"],
            "rows": [[f"HBNH{tag.upper()}", "Horizon Scholars Hostel", "BOYS", 3]],
        },
        {
            "name": "Hostel_Rooms",
            "headers": ["Hostel Code", "Floor Code", "Floor Number", "Room Number", "Room Name", "Capacity", "Monthly Fee"],
            "rows": [[f"HBNH{tag.upper()}", "G", 0, "G101", "Room G101", 2, 7000]],
        },
        {
            "name": "Attendance",
            "headers": ["Student Email", "Attendance Date", "Status"],
            "rows": [[stu_email, date.today().isoformat(), "PRESENT"]],
        },
    ])

    wb_res = httpx.post(
        f"{API_BASE}/api/admin/institutes/onboard-workbook",
        headers=auth_headers(SUPER_TOKEN),
        data={"mode": "COMMIT", "institute_id": new_institute_id},
        files={"file": ("master.xlsx", master_xlsx, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")},
        timeout=60,
    )
    assert wb_res.status_code == 200, wb_res.text
    wj = wb_res.json()
    assert wj["institute_id"] == new_institute_id
    assert wj["total_failed"] == 0, f"Unexpected failures: {wj}"
    assert wj["total_imported"] >= 16

    # Verify every module's records in PostgreSQL are tagged strictly to new_institute_id
    assert db_query("SELECT COUNT(*) FROM public.profiles WHERE institute_id = %s;", (new_institute_id,))[0][0] == 3
    assert db_query("SELECT COUNT(*) FROM public.buildings WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.rooms WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.campus_facilities WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.academic_classes WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.academic_sections WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.academic_subjects WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.student_fee_structures WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.staff_salary_structures WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.library_books WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.inventory_items WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.vehicles WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.transport_routes WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.hostel_buildings WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.hostel_rooms WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1
    assert db_query("SELECT COUNT(*) FROM public.hostel_beds WHERE institute_id = %s;", (new_institute_id,))[0][0] == 2
    assert db_query("SELECT COUNT(*) FROM public.attendance_daily_records WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1

    # 5. Now test logging in as the NEW Institute's Admin and uploading a Library Book WITHOUT specifying institute_id
    #    -> Must automatically tag to new_institute_id!
    new_admin_rows = db_query("SELECT id FROM public.profiles WHERE email = %s;", (admin_email,))
    new_admin_token = make_token(str(new_admin_rows[0][0]), "admin", new_institute_id, admin_email)
    new_book_res = httpx.post(
        f"{API_BASE}/api/library/books/import/upload",
        headers=auth_headers(new_admin_token),
        data={"mode": "COMMIT"},
        files={"file": ("book.csv", f"Title,Author,ISBN13,Copies\nClean Code {tag},Robert Martin,978-0132-{tag},2\n".encode("utf-8"), "text/csv")},
        timeout=20,
    )
    assert new_book_res.status_code == 200, new_book_res.text
    assert new_book_res.json()["institute_id"] == new_institute_id
    assert db_query("SELECT COUNT(*) FROM public.library_books WHERE institute_id = %s;", (new_institute_id,))[0][0] == 2

    # 6. Also test New Institute Admin bulk-uploading Student Fee Invoices, Staff Salary Payouts & Library Members
    inv_res = httpx.post(
        f"{API_BASE}/api/payment-management/student-fees/bulk-import",
        headers=auth_headers(new_admin_token),
        json={"entity": "invoices", "mode": "COMMIT", "rows": [
            {"student_email": stu_email, "title": "Term 1 Tuition", "fee_type": "Tuition", "amount": 25000, "due_date": date.today().isoformat()},
        ]},
        timeout=20,
    )
    assert inv_res.status_code == 200 and inv_res.json()["imported"] == 1, inv_res.text
    assert db_query("SELECT COUNT(*) FROM public.student_fee_invoices WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1

    pay_res = httpx.post(
        f"{API_BASE}/api/payment-management/staff-salary/bulk-import",
        headers=auth_headers(new_admin_token),
        json={"entity": "payouts", "mode": "COMMIT", "rows": [
            {"staff_email": tea_email, "month": datetime.now().strftime("%Y-%m"), "bonus": 1500, "payment_status": "Paid"},
        ]},
        timeout=20,
    )
    assert pay_res.status_code == 200 and pay_res.json()["imported"] == 1, pay_res.text
    assert db_query("SELECT COUNT(*) FROM public.staff_salary_payouts WHERE institute_id = %s;", (new_institute_id,))[0][0] == 1

    mem_res = httpx.post(
        f"{API_BASE}/api/library/books/import/upload",
        headers=auth_headers(new_admin_token),
        data={"entity": "members", "mode": "COMMIT"},
        files={"file": ("members.csv", f"Email,Membership Type,Borrowing Limit\n{stu_email},Student,4\n{tea_email},Teacher,6\n".encode("utf-8"), "text/csv")},
        timeout=20,
    )
    assert mem_res.status_code == 200 and mem_res.json()["imported"] == 2, mem_res.text
    assert db_query("SELECT COUNT(*) FROM public.library_members WHERE institute_id = %s;", (new_institute_id,))[0][0] == 2


# ============================================================================
# 6. STRICT ADMIN / SUPER_ADMIN ONLY RBAC + NEW MODULES & STORED PROC AUDIT
# ============================================================================

def test_only_admin_and_super_admin_can_bulk_upload():
    """Verify every bulk upload/template endpoint strictly rejects non-admin/non-super_admin roles with 403."""
    non_admin_tokens = [
        ("teacher", TEACHER_TOKEN),
        ("student", make_token("30000000-0000-0000-0000-000000000001", "student", INSTITUTE_A, "aarav@shamiit.com")),
        ("finance", make_token("40000000-0000-0000-0000-000000000001", "finance", INSTITUTE_A, "fin@shamiit.com")),
        ("library", make_token("40000000-0000-0000-0000-000000000002", "library", INSTITUTE_A, "lib@shamiit.com")),
        ("hr", make_token("40000000-0000-0000-0000-000000000003", "hr", INSTITUTE_A, "hr@shamiit.com")),
        ("transport", make_token("40000000-0000-0000-0000-000000000004", "transport", INSTITUTE_A, "trn@shamiit.com")),
        ("hostel", make_token("40000000-0000-0000-0000-000000000005", "hostel", INSTITUTE_A, "hst@shamiit.com")),
        ("director", make_token("40000000-0000-0000-0000-000000000006", "director", INSTITUTE_A, "dir@shamiit.com")),
    ]
    template_endpoints = [
        "/api/auth/users/template?format=csv",
        "/api/payment-management/student-fees/template?entity=structures&format=csv",
        "/api/payment-management/staff-salary/template?entity=structures&format=csv",
        "/api/library/books/template?format=csv",
        "/api/attendance/template?entity=student&format=csv",
        "/api/inventory/template?entity=items&format=csv",
        "/api/campus/template?entity=buildings&format=csv",
        "/api/classes/bulk/template?entity=classes&format=csv",
        "/api/transport/bulk/template?entity=vehicles&format=csv",
        "/api/hostel/bulk/template?entity=rooms&format=csv",
        "/api/admin/institutes/onboarding-template",
    ]
    upload_endpoints = [
        ("/api/auth/bulk-import/upload", {"mode": "PREVIEW"}),
        ("/api/payment-management/student-fees/bulk-import/upload", {"entity": "structures", "mode": "PREVIEW"}),
        ("/api/payment-management/staff-salary/bulk-import/upload", {"entity": "structures", "mode": "PREVIEW"}),
        ("/api/library/books/import/upload", {"mode": "PREVIEW"}),
        ("/api/attendance/bulk-import/upload", {"entity": "student", "mode": "PREVIEW"}),
        ("/api/inventory/bulk-import/upload", {"entity": "items", "mode": "PREVIEW"}),
        ("/api/campus/bulk-import/upload", {"entity": "buildings", "mode": "PREVIEW"}),
        ("/api/classes/bulk-import/upload", {"entity": "classes", "mode": "PREVIEW"}),
        ("/api/transport/bulk-import/upload", {"entity": "vehicles", "mode": "PREVIEW"}),
        ("/api/hostel/bulk-import/upload", {"entity": "rooms", "mode": "PREVIEW"}),
        ("/api/admin/institutes/onboard-workbook", {"mode": "PREVIEW"}),
    ]
    dummy_csv = b"ColA,ColB\nval1,val2\n"
    for role_name, tok in non_admin_tokens:
        for ep in template_endpoints:
            r = httpx.get(f"{API_BASE}{ep}", headers=auth_headers(tok), timeout=15)
            assert r.status_code == 403, f"Expected 403 for {role_name} on GET {ep}, got {r.status_code}: {r.text}"
        for ep, data in upload_endpoints:
            r = httpx.post(
                f"{API_BASE}{ep}",
                headers=auth_headers(tok),
                data=data,
                files={"file": ("test.csv", dummy_csv, "text/csv")},
                timeout=15,
            )
            assert r.status_code == 403, f"Expected 403 for {role_name} on POST {ep}, got {r.status_code}: {r.text}"


def test_stored_procedure_architecture_no_direct_sql():
    """Verify bulk_onboarding.py delegates all DB operations to stored functions with zero raw table SQL."""
    candidate_paths = [
        "/app/app/api/bulk_onboarding.py",
        os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "backend", "app", "api", "bulk_onboarding.py")),
    ]
    target_path = next((p for p in candidate_paths if os.path.isfile(p)), None)
    assert target_path is not None
    with open(target_path, "r", encoding="utf-8") as f:
        src = f.read()
    for forbidden in ("INSERT INTO ", "DELETE FROM ", "FROM public.", "UPDATE public."):
        assert forbidden not in src, f"Direct SQL pattern '{forbidden}' still found in bulk_onboarding.py"
    assert "public.fn_bulk_" in src and "public.fn_onboard_" in src


def test_academics_transport_hostel_and_library_members_bulk_edge_cases(cleanup_registry):
    tag = uuid.uuid4().hex[:5].upper()
    cls_code = f"QAC{tag}"
    sub_code = f"QAS{tag}"
    veh_no = f"KA01QA{tag}"
    rt_code = f"RTQA{tag}"
    hb_code = f"HBQA{tag}"
    cleanup_registry["acad_classes"].append(cls_code)
    cleanup_registry["acad_subjects"].append(sub_code)
    cleanup_registry["vehicles"].append(veh_no)
    cleanup_registry["routes"].append(rt_code)
    cleanup_registry["hostels"].append(hb_code)

    # Templates & Exports (.xlsx & .csv)
    for ep in [
        "/api/classes/bulk/template?entity=classes&format=xlsx",
        "/api/classes/bulk/template?entity=sections&format=csv",
        "/api/classes/bulk/template?entity=subjects&format=xlsx",
        "/api/classes/bulk/export?entity=classes&format=xlsx",
        "/api/transport/bulk/template?entity=vehicles&format=xlsx",
        "/api/transport/bulk/template?entity=routes&format=csv",
        "/api/transport/bulk/template?entity=stops&format=xlsx",
        "/api/transport/bulk/export?entity=vehicles&format=xlsx",
        "/api/hostel/bulk/template?entity=buildings&format=xlsx",
        "/api/hostel/bulk/template?entity=rooms&format=csv",
        "/api/hostel/bulk/export?entity=rooms&format=xlsx",
        "/api/library/books/template?entity=members&format=xlsx",
        "/api/library/members/export/full?format=xlsx",
    ]:
        r = httpx.get(f"{API_BASE}{ep}", headers=auth_headers(ADMIN_TOKEN), timeout=20)
        assert r.status_code == 200, f"Failed GET {ep}: {r.status_code} {r.text}"

    # Academics: Classes + Sections + Subjects
    ac_res = httpx.post(
        f"{API_BASE}/api/classes/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "classes", "mode": "COMMIT", "rows": [
            {"class_name": f"QA Class {tag}", "code": cls_code, "stage": "Secondary", "display_order": 50},
            {"class_name": "", "code": "EMPTY"},
        ]},
        timeout=20,
    )
    assert ac_res.status_code == 200 and ac_res.json()["imported"] == 1 and ac_res.json()["failed"] == 1

    sec_res = httpx.post(
        f"{API_BASE}/api/classes/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "sections", "mode": "COMMIT", "rows": [
            {"class": f"QA Class {tag}", "section_name": "Sec A", "section_code": f"{cls_code}A", "capacity": 45},
            {"class": "NON_EXISTENT_CLASS_999", "section_name": "Sec B", "section_code": "BADB"},
        ]},
        timeout=20,
    )
    assert sec_res.status_code == 200 and sec_res.json()["imported"] == 1 and sec_res.json()["failed"] == 1

    sub_res = httpx.post(
        f"{API_BASE}/api/classes/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "subjects", "mode": "COMMIT", "rows": [
            {"subject_name": f"QA Robotics {tag}", "code": sub_code, "type": "Elective", "periods_per_week": 4},
        ]},
        timeout=20,
    )
    assert sub_res.status_code == 200 and sub_res.json()["imported"] == 1

    # Transport: Vehicles -> Routes -> Stops (with out-of-range lat edge case)
    vh_res = httpx.post(
        f"{API_BASE}/api/transport/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "vehicles", "mode": "COMMIT", "rows": [
            {"vehicle_no": veh_no, "bus_number": f"B-{tag}", "seating_capacity": 45, "fuel_type": "CNG"},
            {"vehicle_no": "", "bus_number": "MISSING"},
        ]},
        timeout=20,
    )
    assert vh_res.status_code == 200 and vh_res.json()["imported"] == 1 and vh_res.json()["failed"] == 1

    rt_res = httpx.post(
        f"{API_BASE}/api/transport/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "routes", "mode": "COMMIT", "rows": [
            {"route_code": rt_code, "route_name": f"QA Route {tag}", "vehicle_no": veh_no, "distance_km": 12.5},
        ]},
        timeout=20,
    )
    assert rt_res.status_code == 200 and rt_res.json()["imported"] == 1

    stp_res = httpx.post(
        f"{API_BASE}/api/transport/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "stops", "mode": "COMMIT", "rows": [
            {"route_code": rt_code, "stop_name": "QA Stop 1", "stop_order": 1, "latitude": 12.9716, "longitude": 77.5946},
            {"route_code": rt_code, "stop_name": "Bad Lat Stop", "stop_order": 2, "latitude": 195.0, "longitude": 77.59},
        ]},
        timeout=20,
    )
    assert stp_res.status_code == 200 and stp_res.json()["imported"] == 1 and stp_res.json()["failed"] == 1

    # Hostel: Building -> Rooms (verifies auto-floor + auto-bed generation)
    hb_res = httpx.post(
        f"{API_BASE}/api/hostel/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "buildings", "mode": "COMMIT", "rows": [
            {"hostel_code": hb_code, "hostel_name": f"QA Hostel {tag}", "gender_policy": "BOYS", "total_floors": 2},
        ]},
        timeout=20,
    )
    assert hb_res.status_code == 200 and hb_res.json()["imported"] == 1

    hr_res = httpx.post(
        f"{API_BASE}/api/hostel/bulk-import",
        headers=auth_headers(ADMIN_TOKEN),
        json={"entity": "rooms", "mode": "COMMIT", "rows": [
            {"hostel_code": hb_code, "floor_code": "G", "floor_number": 0, "room_number": f"HR{tag}", "capacity": 2, "monthly_fee": 6000},
            {"hostel_code": "NO_SUCH_HOSTEL", "room_number": "999"},
        ]},
        timeout=20,
    )
    assert hr_res.status_code == 200 and hr_res.json()["imported"] == 1 and hr_res.json()["failed"] == 1
    bed_cnt = db_query(
        "SELECT COUNT(*) FROM public.hostel_beds WHERE building_id IN (SELECT id FROM public.hostel_buildings WHERE code = %s);",
        (hb_code,),
    )[0][0]
    assert bed_cnt == 2


if __name__ == "__main__":
    import inspect
    import time
    import traceback

    # Wait briefly for API readiness when invoked right after container restart
    for _ in range(15):
        try:
            hr = httpx.get(f"{API_BASE}/health", timeout=3.0)
            if hr.status_code == 200:
                break
        except Exception:
            pass
        time.sleep(1.0)

    # Execute all test_* functions with the cleanup_registry generator fixture
    fixture_fn = getattr(cleanup_registry, "__pytest_wrapped__", None)
    raw_fixture = fixture_fn.obj if fixture_fn is not None else cleanup_registry
    gen = raw_fixture()
    registry = next(gen)

    tests = [
        (name, obj)
        for name, obj in list(globals().items())
        if name.startswith("test_") and callable(obj)
    ]
    passed = 0
    failed = 0
    try:
        for name, fn in tests:
            sig = inspect.signature(fn)
            try:
                if "cleanup_registry" in sig.parameters:
                    fn(registry)
                else:
                    fn()
                print(f"[PASS] {name}")
                passed += 1
            except Exception:
                print(f"[FAIL] {name}")
                traceback.print_exc()
                failed += 1
    finally:
        try:
            gen.close()
        except Exception as cleanup_err:
            print(f"[WARN] cleanup error: {cleanup_err}")

    print(f"\nSUMMARY: {passed} passed, {failed} failed out of {len(tests)} tests")
    sys.exit(1 if failed else 0)

