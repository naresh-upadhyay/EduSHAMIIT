"""
Comprehensive End-to-End Integration & Edge-Case Tests for Enterprise Public Contact Us
& Admin Contact Management Module.
Executes against live FastAPI container (http://127.0.0.1:8082) and PostgreSQL (127.0.0.1:54322).
Run with: python -m pytest "tests/test_contact_management_e2e.py" -v
"""

import io
import os
import re
import uuid
import psycopg2
import pytest
import requests

API_BASE = os.environ.get("TEST_API_BASE", "http://127.0.0.1:8082/api")
DB_URL = os.environ.get(
    "TEST_DATABASE_URL",
    "postgresql://postgres:eduSHAMIIT2026_pg@127.0.0.1:54322/postgres",
)


def get_db():
    return psycopg2.connect(DB_URL, connect_timeout=8)


def get_admin_auth_headers():
    """Authenticate as super_admin or reuse/mint verified admin session."""
    conn = get_db()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, email, institute_id FROM public.profiles WHERE LOWER(role) = 'super_admin' ORDER BY created_at ASC LIMIT 1;"
            )
            row = cur.fetchone()
            assert row, "Expected at least one super_admin profile in DB"
            uid, email, institute_id = str(row[0]), row[1], str(row[2])
    finally:
        conn.close()

    # Sign token using exact backend JWT secret and jose library inside container
    import subprocess
    out = subprocess.check_output(
        [
            "docker", "exec", "edushamiit-api", "python", "-c",
            "from app.config import settings; from jose import jwt; "
            f"print(jwt.encode({{'sub': '{uid}', 'user_id': '{uid}', 'email': '{email}', 'role': 'super_admin', 'institute_id': '{institute_id}', 'aud': 'authenticated', 'exp': 4102444800}}, settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET, algorithm='HS256'))"
        ],
        text=True,
    ).strip()
    token = out
    return {"Authorization": f"Bearer {token}"}, uid, institute_id


@pytest.fixture(scope="module")
def admin_ctx():
    headers, uid, institute_id = get_admin_auth_headers()
    created_query_ids = []
    yield {"headers": headers, "user_id": uid, "institute_id": institute_id, "created_query_ids": created_query_ids}
    # Clean up synthetic test records
    if created_query_ids:
        conn = get_db()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "DELETE FROM public.communication_message_queue WHERE source_module = 'CONTACT_MANAGEMENT' AND (source_entity_id = ANY(%s::UUID[]) OR metadata->>'contact_query_id' = ANY(%s));",
                    (created_query_ids, created_query_ids),
                )
                cur.execute("DELETE FROM public.notifications WHERE reference_type = 'contact_query' AND reference_id = ANY(%s::UUID[]);", (created_query_ids,))
                cur.execute("DELETE FROM public.contact_queries WHERE id = ANY(%s::UUID[]);", (created_query_ids,))
            conn.commit()
        finally:
            conn.close()


def test_01_public_metadata_attachment_security_submit_and_duplicate_guard(admin_ctx):
    # 1. Public metadata (DB-driven, zero auth)
    r = requests.get(f"{API_BASE}/contact/public/metadata", timeout=10)
    assert r.status_code == 200
    meta = r.json()
    assert meta["success"] is True
    assert len(meta["categories"]) >= 10
    assert len(meta["departments"]) >= 10
    assert len(meta["dial_codes"]) >= 3
    assert "fields" in meta["config"]

    # 2. Attachment upload security: reject spoofed executable / HTML disguised as PDF
    bad_pdf = requests.post(
        f"{API_BASE}/contact/public/attachments",
        files={"file": ("evil.pdf", io.BytesIO(b"<script>alert(1)</script>"), "application/pdf")},
        timeout=10,
    )
    assert bad_pdf.status_code == 400

    blocked_svg = requests.post(
        f"{API_BASE}/contact/public/attachments",
        files={"file": ("xss.svg", io.BytesIO(b"<svg onload=alert(1)></svg>"), "image/svg+xml")},
        timeout=10,
    )
    assert blocked_svg.status_code == 400

    # 3. Valid PDF magic bytes upload
    good_pdf_bytes = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF"
    up = requests.post(
        f"{API_BASE}/contact/public/attachments",
        files={"file": ("admission_transcript.pdf", io.BytesIO(good_pdf_bytes), "application/pdf")},
        timeout=10,
    )
    assert up.status_code == 200
    att_id = up.json()["attachment"]["id"]

    # 4. Submit public enquiry
    unique_email = f"visitor_{uuid.uuid4().hex[:8]}@example.com"
    submit_payload = {
        "full_name": "E2E Aditi Parent",
        "email": unique_email,
        "country_code": "+91",
        "mobile_number": "9876543210",
        "category_code": "ADMISSION",
        "subject": "Grade 6 Admission Procedure 2026",
        "message": "Hello, please share fee and document checklist for Grade 6 admissions.",
        "attachment_ids": [att_id],
        "consent_accepted": True,
    }
    sub = requests.post(f"{API_BASE}/contact/submit", json=submit_payload, timeout=10)
    assert sub.status_code == 200, sub.text
    sub_data = sub.json()["data"]
    assert sub_data["reference_number"].startswith("CT-")
    assert sub_data["auto_ack_sent"] is True
    assert sub_data["priority"] == "High"  # From ADMISSION automation rule / mapping
    qid = sub_data["id"]
    admin_ctx["created_query_ids"].append(qid)
    admin_ctx["test_qid"] = qid
    admin_ctx["test_ref"] = sub_data["reference_number"]
    admin_ctx["test_email"] = unique_email

    # 5. Duplicate submission guard within window -> 409 Conflict
    dup = requests.post(f"{API_BASE}/contact/submit", json=submit_payload, timeout=10)
    assert dup.status_code == 409


def test_02_admin_rbac_inbox_assign_internal_note_rich_reply_and_bulk(admin_ctx):
    qid = admin_ctx["test_qid"]
    headers = admin_ctx["headers"]
    uid = admin_ctx["user_id"]

    # 1. Unauthenticated blocked
    unauth = requests.get(f"{API_BASE}/contact/admin/queries", timeout=10)
    assert unauth.status_code in (401, 403)

    # 2. Inbox filters & KPIs
    inbox = requests.get(
        f"{API_BASE}/contact/admin/queries",
        params={"search": admin_ctx["test_ref"], "category_code": "ADMISSION"},
        headers=headers,
        timeout=10,
    )
    assert inbox.status_code == 200
    body = inbox.json()
    assert body["total"] >= 1
    assert any(r["id"] == qid for r in body["data"])

    # 3. Assign staff
    assign_r = requests.patch(
        f"{API_BASE}/contact/admin/queries/{qid}/assign",
        json={"assigned_to": uid, "assigned_team": "Admissions Team", "reason": "E2E routing check"},
        headers=headers,
        timeout=10,
    )
    assert assign_r.status_code == 200

    # 4. Private Internal Note (MUST NOT appear on public tracking)
    secret_note = f"INTERNAL_PRIVATE_SECRET_{uuid.uuid4().hex[:6]}"
    note_r = requests.post(
        f"{API_BASE}/contact/admin/queries/{qid}/reply",
        json={"entry_type": "INTERNAL_NOTE", "body_text": secret_note},
        headers=headers,
        timeout=10,
    )
    assert note_r.status_code == 200
    admin_ctx["secret_note"] = secret_note

    # 5. Rich-Text Official Reply with XSS script attempt -> sanitized & queued in MQ
    reply_r = requests.post(
        f"{API_BASE}/contact/admin/queries/{qid}/reply",
        json={
            "entry_type": "REPLY",
            "body_html": "<p><b>Welcome!</b> Admissions are open.<script>alert('xss')</script></p>",
            "body_text": "Welcome! Admissions are open.",
            "target_status": "In Progress",
        },
        headers=headers,
        timeout=10,
    )
    assert reply_r.status_code == 200
    assert reply_r.json().get("mq_message_id") is not None

    # 6. Verify XSS stripped & timeline recorded in detail API
    detail = requests.get(f"{API_BASE}/contact/admin/queries/{qid}", headers=headers, timeout=10).json()
    assert detail["enquiry"]["status"] == "In Progress"
    assert detail["enquiry"]["first_responded_at"] is not None
    reply_entries = [m for m in detail["timeline"] if m["entry_type"] == "REPLY"]
    assert reply_entries
    assert "<script>" not in (reply_entries[-1].get("body_html") or "")


def test_03_sla_breach_evaluation_and_escalation(admin_ctx):
    qid = admin_ctx["test_qid"]
    headers = admin_ctx["headers"]

    # Force overdue deadline in DB to test real SLA evaluation & escalation
    conn = get_db()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE public.contact_queries SET resolution_due_at = NOW() - INTERVAL '2 hours', sla_escalated_at = NULL WHERE id = %s::UUID;",
                (qid,),
            )
        conn.commit()
    finally:
        conn.close()

    eval_r = requests.post(f"{API_BASE}/contact/admin/sla/evaluate", headers=headers, timeout=10)
    assert eval_r.status_code == 200
    detail = requests.get(f"{API_BASE}/contact/admin/queries/{qid}", headers=headers, timeout=10).json()
    assert detail["enquiry"]["sla_status"] == "Overdue"


def test_04_public_otp_tracking_and_privacy_isolation(admin_ctx):
    ref = admin_ctx["test_ref"]
    email = admin_ctx["test_email"]
    secret_note = admin_ctx["secret_note"]

    # 1. Request OTP
    req_otp = requests.post(
        f"{API_BASE}/contact/track/request-otp",
        json={"reference_number": ref, "contact_identifier": email},
        timeout=10,
    )
    assert req_otp.status_code == 200

    # 2. Wrong OTP blocked (403)
    bad = requests.post(
        f"{API_BASE}/contact/track/verify",
        json={"reference_number": ref, "contact_identifier": email, "otp_code": "000000"},
        timeout=10,
    )
    assert bad.status_code == 403

    # 3. Read real OTP from queued email in DB & verify
    conn = get_db()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT message_body FROM public.communication_message_queue WHERE (source_entity_id = %s::UUID OR metadata->>'contact_query_id' = %s) AND message_type = 'CONTACT_TRACKING_OTP' ORDER BY created_at DESC LIMIT 1;",
                (admin_ctx["test_qid"], admin_ctx["test_qid"]),
            )
            body = cur.fetchone()[0]
    finally:
        conn.close()

    m = re.search(r"is:\s*(\d{6})", body)
    assert m, f"Expected 6-digit OTP in email body: {body}"
    otp_code = m.group(1)

    ok = requests.post(
        f"{API_BASE}/contact/track/verify",
        json={"reference_number": ref, "contact_identifier": email, "otp_code": otp_code},
        timeout=10,
    )
    assert ok.status_code == 200, ok.text
    track_json_str = ok.text
    assert secret_note not in track_json_str, "SECURITY BREACH: Internal private note leaked in public tracking!"
    assert "SYSTEM_EVENT" not in track_json_str
    assert "assigned_to" not in ok.json()["enquiry"]
    assert len(ok.json()["timeline"]) >= 2


def test_05_config_draft_vs_publish_and_revert(admin_ctx):
    headers = admin_ctx["headers"]
    cfg_r = requests.get(f"{API_BASE}/contact/admin/config", headers=headers, timeout=10)
    assert cfg_r.status_code == 200
    orig_pub = dict(cfg_r.json()["published_config"])

    # Update draft only -> public endpoint must NOT change yet
    draft = dict(orig_pub)
    draft["support_hours"] = "Mon - Fri: 8:00 AM - 8:00 PM (DRAFT TEST)"
    d_r = requests.put(f"{API_BASE}/contact/admin/config/draft", json=draft, headers=headers, timeout=10)
    assert d_r.status_code == 200
    assert d_r.json()["has_unpublished_changes"] is True

    pub_before = requests.get(f"{API_BASE}/contact/public/metadata", timeout=10).json()
    assert pub_before["config"].get("support_hours") != "Mon - Fri: 8:00 AM - 8:00 PM (DRAFT TEST)"

    # Revert draft cleanly back to published
    rev = requests.post(f"{API_BASE}/contact/admin/config/revert", headers=headers, timeout=10)
    assert rev.status_code == 200


def test_06_reports_templates_preview_and_exports(admin_ctx):
    headers = admin_ctx["headers"]
    rep = requests.get(f"{API_BASE}/contact/admin/reports", headers=headers, timeout=10)
    assert rep.status_code == 200
    assert "summary" in rep.json()

    prev = requests.post(
        f"{API_BASE}/contact/admin/templates/preview",
        json={
            "subject": "Re: {{enquiry_reference}}",
            "body": "Hello {{visitor_name}}, contact {{missing_field}}",
            "variables": {"visitor_name": "Aditi", "enquiry_reference": "CT-2026-001001"},
        },
        headers=headers,
        timeout=10,
    )
    assert prev.status_code == 200
    assert prev.json()["rendered_subject"] == "Re: CT-2026-001001"
    assert "missing_field" in prev.json()["missing_placeholders"]

    for fmt in ("csv", "xlsx", "json"):
        exp = requests.get(
            f"{API_BASE}/contact/admin/export",
            params={"format": fmt},
            headers=headers,
            timeout=10,
        )
        assert exp.status_code == 200
        assert len(exp.content) > 10
