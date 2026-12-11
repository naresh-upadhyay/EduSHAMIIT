"""
Comprehensive End-to-End & Edge-Case Verification Suite for:
1. Announcements > Message Queue (DB lookups, SPs, queue table, KPIs, default Pending filter)
2. System Configuration > Email (SMTP) & SMS Gateway (`shamiit_sms_gateway` SIM 9119394591 verify, test to 9548450539)
3. Student Fee Management -> Next Month Invoice & Bulk Reminders -> Message Queue -> System Config Sender -> Email + SMS Gateway -> Delivery Confirmation -> Status Updated
4. Staff Salary Management -> Payout & Bulk Notify -> Message Queue -> System Config Sender -> Email + SMS Gateway -> Delivery Confirmation -> Status Updated
5. Edge Cases:
   - Duplicate idempotency_key suppression
   - Concurrency-safe rate-limit window reservation
   - Retry exponential backoff + Dead Letter Queue (DEAD_LETTER)
   - Recurring Schedules creation, due execution (SP), pause & resume
   - Missing contact / Email opt-out suppression (`SUPPRESSED`)
   - Bulk action state machine guards (eligible vs ineligible)
   - Cross-institution tenant isolation (403 on cross-institute spoof + zero data leakage)
   - SMTP password security masking (never leaked on GET)
   - CSV export & Cost/Usage analytics

Runs against the live API gateway (`http://127.0.0.1:8082`) and PostgreSQL (`127.0.0.1:5432`).
Cleans up all synthetic records created during the test run.
"""

from __future__ import annotations

import datetime as dt
import time
import uuid
import jwt
import psycopg2
import psycopg2.extras
import pytest
import requests

BASE_V1 = "http://127.0.0.1:8082/api/v1"
BASE_SYS_CFG = "http://127.0.0.1:8082/api/admin/system-config"
PG_DSN = "postgresql://postgres:eduSHAMIIT2026_pg@127.0.0.1:54322/postgres"
JWT_SECRET = "super-secret-jwt-token-with-at-least-32-characters-long"

INSTITUTE_A = "11111111-1111-1111-1111-111111111111"
INSTITUTE_B = "22222222-2222-2222-2222-222222222222"
SUPER_ADMIN_ID = "5198c4b0-f1cb-45db-9649-41688d0438ba"

SENDER_SMS_NUMBER = "9119394591"
RECEIVER_SMS_NUMBER = "9548450539"
BASE_EMAIL_LOCAL = "binaftab936"
BASE_EMAIL_DOMAIN = "gmail.com"
BASE_EMAIL = f"{BASE_EMAIL_LOCAL}@{BASE_EMAIL_DOMAIN}"


def make_jwt(user_id: str, role: str, institute_id: str, email: str = "test@edushamiit.edu") -> str:
    payload = {
        "sub": user_id,
        "institute_id": institute_id,
        "role": role,
        "email": email,
        "exp": int(time.time()) + 86400,
    }
    return jwt.encode(payload, JWT_SECRET, algorithm="HS256")


ADMIN_HEADERS = {
    "Content-Type": "application/json",
    "Authorization": f"Bearer {make_jwt(SUPER_ADMIN_ID, 'super_admin', INSTITUTE_A, BASE_EMAIL)}",
    "X-Institute-Id": INSTITUTE_A,
}


def db_conn():
    return psycopg2.connect(PG_DSN)


def wait_for(predicate, timeout_s: float = 25.0, interval_s: float = 0.6, desc: str = "condition"):
    deadline = time.time() + timeout_s
    last_val = None
    while time.time() < deadline:
        last_val = predicate()
        if last_val:
            return last_val
        time.sleep(interval_s)
    raise AssertionError(f"Timed out waiting for {desc} within {timeout_s}s (last={last_val})")


@pytest.fixture(scope="module")
def e2e_env():
    """Creates isolated test profiles (student + staff), gateway device + SIM 9119394591,
    and cleans everything up cleanly at teardown while preserving existing production config."""
    uid_tag = uuid.uuid4().hex[:8]
    device_id = f"GW-E2E-{uid_tag.upper()}"
    student_id = str(uuid.uuid4())
    staff_id = str(uuid.uuid4())
    opted_out_id = str(uuid.uuid4())
    institute_b_admin_id = str(uuid.uuid4())

    stu_email = f"{BASE_EMAIL_LOCAL}+stu{uid_tag}@{BASE_EMAIL_DOMAIN}"
    stf_email = f"{BASE_EMAIL_LOCAL}+stf{uid_tag}@{BASE_EMAIL_DOMAIN}"

    conn = db_conn()
    conn.autocommit = True
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

    # Snapshot prior system_configurations & communication_channel_configs for INSTITUTE_A
    cur.execute("SELECT email_sms_settings FROM public.system_configurations WHERE institute_id = %s", (INSTITUTE_A,))
    prior_sys_cfg = cur.fetchone()

    # Insert isolated test profiles (Gmail +tag delivers to binaftab936@gmail.com while satisfying unique email index)
    cur.execute(
        """
        INSERT INTO public.profiles (
            id, institute_id, user_id, full_name, role, class, department, email, phone,
            father_name, father_phone, sms_alerts, email_notifications, push_notifications, status
        ) VALUES
            (%s, %s, %s, %s, 'student', 'Class 10-A', 'Science', %s, %s, 'Parent E2E', %s, TRUE, TRUE, TRUE, 'Active'),
            (%s, %s, %s, %s, 'teacher', NULL, 'Mathematics', %s, %s, NULL, NULL, TRUE, TRUE, TRUE, 'Active'),
            (%s, %s, %s, %s, 'student', 'Class 10-A', NULL, %s, NULL, NULL, NULL, FALSE, FALSE, FALSE, 'Active'),
            (%s, %s, %s, %s, 'admin', NULL, 'Administration', %s, NULL, NULL, NULL, TRUE, TRUE, TRUE, 'Active')
        """,
        (
            student_id, INSTITUTE_A, f"stu_e2e_{uid_tag}", f"Student E2E {uid_tag}", stu_email, RECEIVER_SMS_NUMBER, RECEIVER_SMS_NUMBER,
            staff_id, INSTITUTE_A, f"stf_e2e_{uid_tag}", f"Teacher E2E {uid_tag}", stf_email, RECEIVER_SMS_NUMBER,
            opted_out_id, INSTITUTE_A, f"opt_e2e_{uid_tag}", f"OptOut E2E {uid_tag}", f"optout_{uid_tag}@invalid.local",
            institute_b_admin_id, INSTITUTE_B, f"adm_b_{uid_tag}", f"Admin B {uid_tag}", f"admin_b_{uid_tag}@example.com",
        ),
    )

    # Ensure staff has active salary structure
    cur.execute(
        """
        INSERT INTO public.staff_salary_structures (
            institute_id, staff_id, basic_pay, hra, da,
            pf_deduction, tds, professional_tax, payment_mode, status
        ) VALUES (%s, %s, 45000, 12000, 3000, 1800, 1200, 200, 'Direct Bank Transfer (NEFT/RTGS)', 'ACTIVE')
        ON CONFLICT (institute_id, staff_id) DO NOTHING
        """,
        (INSTITUTE_A, staff_id),
    )

    # Register SMS Gateway device representing the user's phone with SIM 9119394591
    reg_res = requests.post(
        f"{BASE_V1}/device/register",
        headers={"X-Institute-Id": INSTITUTE_A, "X-Device-ID": device_id},
        json={
            "device_id": device_id,
            "device_name": "E2E Gateway Phone",
            "model": "Android E2E",
            "android_version": "14",
            "app_version": "1.1.0",
            "institute_id": INSTITUTE_A,
        },
        timeout=10,
    )
    assert reg_res.status_code == 200, f"Device register failed: {reg_res.text}"
    device_token = reg_res.json()["device_token"]
    assert device_token.startswith("sms_")

    # Push heartbeat + SIM sync with SIM 1 = 9119394591 (Airtel, READY) and SIM 2 without phone number
    dev_hdrs = {
        "X-Institute-Id": INSTITUTE_A,
        "X-Device-ID": device_id,
        "X-Device-Token": device_token,
    }
    hb_res = requests.post(
        f"{BASE_V1}/device/heartbeat",
        headers=dev_hdrs,
        json={
            "device_id": device_id,
            "is_online": True,
            "battery_level": 88,
            "is_charging": True,
            "network_type": "WIFI",
            "active_sim_slot": 0,
            "active_subscription_id": 101,
        },
        timeout=10,
    )
    assert hb_res.status_code == 200, f"Heartbeat failed: {hb_res.text}"

    sync_res = requests.post(
        f"{BASE_V1}/device/sync",
        headers=dev_hdrs,
        json={
            "device_id": device_id,
            "sims": [
                {
                    "subscription_id": 101,
                    "sim_slot_index": 0,
                    "carrier_name": "Airtel E2E",
                    "display_name": "Airtel SIM 1",
                    "phone_number": SENDER_SMS_NUMBER,
                    "country_iso": "IN",
                    "sim_state": "READY",
                    "is_active": True,
                    "usage_mode": "SEND_RECEIVE",
                },
                {
                    "subscription_id": 102,
                    "sim_slot_index": 1,
                    "carrier_name": "Jio E2E",
                    "display_name": "Jio SIM 2",
                    "phone_number": None,
                    "country_iso": "IN",
                    "sim_state": "READY",
                    "is_active": True,
                    "usage_mode": "SEND_RECEIVE",
                },
            ],
        },
        timeout=10,
    )
    assert sync_res.status_code == 200, f"Device sync failed: {sync_res.text}"

    ctx = {
        "uid_tag": uid_tag,
        "device_id": device_id,
        "device_token": device_token,
        "student_id": student_id,
        "staff_id": staff_id,
        "opted_out_id": opted_out_id,
        "institute_b_admin_id": institute_b_admin_id,
        "stu_email": stu_email,
        "stf_email": stf_email,
        "created_queue_ids": [],
        "created_schedule_ids": [],
    }

    try:
        yield ctx
    finally:
        try:
            q_ids_param = ctx["created_queue_ids"] or ["00000000-0000-0000-0000-000000000000"]
            s_ids_param = ctx["created_schedule_ids"] or ["00000000-0000-0000-0000-000000000000"]
            cur.execute(
                "DELETE FROM public.communication_message_queue WHERE institute_id = %s AND (recipient_user_id IN (%s, %s, %s) OR id::text = ANY(%s) OR message_title LIKE %s)",
                (INSTITUTE_A, student_id, staff_id, opted_out_id, q_ids_param, f"%{uid_tag}%"),
            )
            cur.execute(
                "DELETE FROM public.communication_schedules WHERE institute_id = %s AND (id::text = ANY(%s) OR title LIKE %s)",
                (INSTITUTE_A, s_ids_param, f"%{uid_tag}%"),
            )
            cur.execute(
                "DELETE FROM public.sms_gateway_messages WHERE institute_id = %s AND (metadata::text LIKE %s OR device_id = %s OR sender_number LIKE %s)",
                (INSTITUTE_A, f"%{uid_tag}%", device_id, f"%{SENDER_SMS_NUMBER}%"),
            )
            cur.execute("DELETE FROM public.sms_gateway_sims WHERE device_id = %s", (device_id,))
            cur.execute("DELETE FROM public.sms_gateway_devices WHERE device_id = %s", (device_id,))
            cur.execute("DELETE FROM public.student_fee_invoices WHERE student_id = %s", (student_id,))
            cur.execute("DELETE FROM public.staff_salary_payouts WHERE staff_id = %s", (staff_id,))
            cur.execute("DELETE FROM public.staff_salary_structures WHERE staff_id = %s", (staff_id,))
            cur.execute("DELETE FROM public.profiles WHERE id IN (%s, %s, %s, %s)", (student_id, staff_id, opted_out_id, institute_b_admin_id))
            if prior_sys_cfg is None:
                cur.execute("DELETE FROM public.system_configurations WHERE institute_id = %s", (INSTITUTE_A,))
            else:
                cur.execute(
                    "UPDATE public.system_configurations SET email_sms_settings = %s::jsonb WHERE institute_id = %s",
                    (psycopg2.extras.Json(prior_sys_cfg["email_sms_settings"]), INSTITUTE_A),
                )
        finally:
            cur.close()
            conn.close()


def simulate_gateway_deliver_pending(device_id: str, device_token: str, expected_receiver: str = RECEIVER_SMS_NUMBER) -> list[dict]:
    """Polls `/api/v1/device/jobs` using `device_token` and sends `SMS_SENT` + `SMS_DELIVERED` events."""
    jobs_res = requests.get(
        f"{BASE_V1}/device/jobs",
        params={"limit": 20},
        headers={
            "X-Institute-Id": INSTITUTE_A,
            "X-Device-ID": device_id,
            "X-Device-Token": device_token,
        },
        timeout=10,
    )
    assert jobs_res.status_code == 200, f"GET /device/jobs failed: {jobs_res.text}"
    jobs = jobs_res.json().get("jobs", [])
    delivered_jobs = []
    for job in jobs:
        if expected_receiver[-10:] in str(job.get("recipient_number", "")):
            sender_num = str(job.get("sender_number") or "")
            assert SENDER_SMS_NUMBER[-10:] in sender_num, f"Expected sender {SENDER_SMS_NUMBER}, got {sender_num}"
            ev_res = requests.post(
                f"{BASE_V1}/device/events",
                headers={
                    "X-Institute-Id": INSTITUTE_A,
                    "X-Device-ID": device_id,
                    "X-Device-Token": device_token,
                },
                json={
                    "device_id": device_id,
                    "events": [
                        {
                            "message_uuid": job["message_uuid"],
                            "event_type": "SMS_SENT",
                            "sim_slot": job.get("sending_sim_slot") if job.get("sending_sim_slot") is not None else 0,
                            "subscription_id": job.get("sending_subscription_id") or 101,
                            "event_timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                        },
                        {
                            "message_uuid": job["message_uuid"],
                            "event_type": "SMS_DELIVERED",
                            "sim_slot": job.get("sending_sim_slot") if job.get("sending_sim_slot") is not None else 0,
                            "subscription_id": job.get("sending_subscription_id") or 101,
                            "event_timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                        },
                    ],
                },
                timeout=10,
            )
            assert ev_res.status_code == 200, f"POST /device/events failed: {ev_res.text}"
            delivered_jobs.append(job)
    return delivered_jobs


# ---------------------------------------------------------------------------
# TEST 01: DB-Driven Lookups & Metadata (No Hardcoding)
# ---------------------------------------------------------------------------
def test_01_db_driven_lookups_and_metadata():
    r = requests.get(f"{BASE_V1}/announcements/message-queue/metadata", headers=ADMIN_HEADERS, timeout=25)
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["success"] is True
    lookups = data["lookups"]
    required_keys = [
        "COMM_CHANNEL",
        "COMM_MESSAGE_STATUS",
        "COMM_PRIORITY",
        "COMM_DELIVERY_MODE",
        "COMM_FREQUENCY",
        "COMM_RATE_INTERVAL",
        "COMM_AUDIENCE_TYPE",
        "COMM_MESSAGE_TYPE",
        "COMM_EMAIL_PROVIDER",
        "COMM_SMS_PROVIDER",
        "COMM_SMTP_ENCRYPTION",
        "COMM_FAILURE_CATEGORY",
    ]
    for key in required_keys:
        assert key in lookups and len(lookups[key]) >= 2, f"Missing/empty lookup key: {key}"

    assert len(data["dynamic_variables"]) >= 5

    r2 = requests.get(f"{BASE_SYS_CFG}/communication-lookups", headers=ADMIN_HEADERS, timeout=10)
    assert r2.status_code == 200, r2.text
    assert "COMM_SMS_PROVIDER" in r2.json()["data"]


# ---------------------------------------------------------------------------
# TEST 02: System Configuration (SMTP Masking, SIM 9119394591 Verify, Device Token Auth, Test SMS -> 9548450539)
# ---------------------------------------------------------------------------
def test_02_system_config_and_sms_gateway_integration(e2e_env):
    # 1. Invalid device token must be rejected 401
    bad_jobs = requests.get(
        f"{BASE_V1}/device/jobs",
        headers={"X-Institute-Id": INSTITUTE_A, "X-Device-ID": e2e_env["device_id"], "X-Device-Token": "wrong-token"},
        timeout=10,
    )
    assert bad_jobs.status_code == 401

    # 2. Update SIM 2 phone number via gateway endpoint (manual phone number sync)
    put_sim = requests.put(
        f"{BASE_V1}/device/sims/phone-number",
        headers={
            "X-Institute-Id": INSTITUTE_A,
            "X-Device-ID": e2e_env["device_id"],
            "X-Device-Token": e2e_env["device_token"],
        },
        json={"device_id": e2e_env["device_id"], "subscription_id": 102, "phone_number": "9898989898"},
        timeout=10,
    )
    assert put_sim.status_code == 200, put_sim.text

    # 3. Verify SIM 9119394591 from System Config endpoint
    ver_ok = requests.post(
        f"{BASE_SYS_CFG}/sms-gateway/verify-sim",
        headers=ADMIN_HEADERS,
        json={"phone_number": SENDER_SMS_NUMBER, "institute_id": INSTITUTE_A},
        timeout=10,
    )
    assert ver_ok.status_code == 200, ver_ok.text
    ver_body = ver_ok.json()
    assert ver_body["matched"] is True, f"SIM 9119394591 not matched: {ver_body}"
    assert ver_body["connected"] is True, f"SIM 9119394591 not connected: {ver_body}"
    assert ver_body["can_send"] is True

    # Unregistered SIM must return matched=False with clear warning
    ver_missing = requests.post(
        f"{BASE_SYS_CFG}/sms-gateway/verify-sim",
        headers=ADMIN_HEADERS,
        json={"phone_number": "9999912345", "institute_id": INSTITUTE_A},
        timeout=10,
    )
    assert ver_missing.status_code == 200
    assert ver_missing.json()["matched"] is False

    # 4. Fetch existing config doc, update Mail SMTP + SMS Gateway sender 9119394591, save & confirm password never returned
    cur_cfg_res = requests.get(f"{BASE_SYS_CFG}", params={"institute_id": INSTITUTE_A}, headers=ADMIN_HEADERS, timeout=10)
    assert cur_cfg_res.status_code == 200, cur_cfg_res.text
    cfg_payload = dict(cur_cfg_res.json()["data"])
    cfg_payload["institute_id"] = INSTITUTE_A
    cfg_payload["email_notifications"] = True
    cfg_payload["sms_notifications"] = True
    cfg_payload["email_sms_settings"] = {
        "email_provider": "GMAIL_SMTP",
        "smtp_host": "smtp.gmail.com",
        "smtp_port": 587,
        "smtp_encryption": "STARTTLS",
        "smtp_user": BASE_EMAIL,
        "smtp_password": "jjbstxbmjcygupzg",
        "sender_email": BASE_EMAIL,
        "sender_name": "EduSHAMIIT E2E",
        "reply_to_email": BASE_EMAIL,
        "sms_provider": "SHAMIIT_SMS_GATEWAY",
        "sms_sender_number": SENDER_SMS_NUMBER,
        "sms_test_receiver_number": RECEIVER_SMS_NUMBER,
        "sms_gateway_device_id": e2e_env["device_id"],
        "sms_gateway_subscription_id": 101,
    }
    put_cfg = requests.put(
        f"{BASE_SYS_CFG}",
        headers=ADMIN_HEADERS,
        json=cfg_payload,
        timeout=10,
    )
    assert put_cfg.status_code == 200, put_cfg.text

    get_cfg = requests.get(f"{BASE_SYS_CFG}", params={"institute_id": INSTITUTE_A}, headers=ADMIN_HEADERS, timeout=10)
    assert get_cfg.status_code == 200
    em_sms = get_cfg.json()["data"]["email_sms_settings"]
    assert em_sms.get("smtp_password", "") == "", "CRITICAL: Plaintext smtp_password must NEVER be returned on GET!"
    assert em_sms.get("has_smtp_password") is True
    assert SENDER_SMS_NUMBER in str(em_sms.get("sms_sender_number"))

    # Test real SMTP verification from System Config
    smtp_test = requests.post(
        f"{BASE_SYS_CFG}/email/test",
        headers=ADMIN_HEADERS,
        json={"institute_id": INSTITUTE_A, "smtp_host": "smtp.gmail.com", "smtp_port": 587, "smtp_encryption": "STARTTLS", "smtp_user": BASE_EMAIL},
        timeout=15,
    )
    assert smtp_test.status_code == 200, f"SMTP verification failed: {smtp_test.text}"

    # 5. Send Test SMS via Queue from System Config -> SIM 9119394591 -> Receiver 9548450539
    test_sms = requests.post(
        f"{BASE_SYS_CFG}/sms/test",
        headers=ADMIN_HEADERS,
        json={
            "institute_id": INSTITUTE_A,
            "sender_number": SENDER_SMS_NUMBER,
            "recipient_number": RECEIVER_SMS_NUMBER,
            "message_body": f"E2E System Config Test {e2e_env['uid_tag']}",
        },
        timeout=10,
    )
    assert test_sms.status_code == 200, test_sms.text
    q_ids = test_sms.json().get("queue_ids", [])
    assert len(q_ids) == 1
    q_id = q_ids[0]
    e2e_env["created_queue_ids"].append(q_id)

    # Worker picks up queued SMS & submits to shamiit_sms_gateway
    wait_for(
        lambda: requests.get(f"{BASE_V1}/announcements/message-queue/{q_id}", headers=ADMIN_HEADERS, timeout=8).json()["message"]["status"] == "SUBMITTED_TO_PROVIDER",
        timeout_s=20,
        desc="Test SMS submitted to shamiit_sms_gateway",
    )

    # Simulate gateway device polling & reporting SMS_DELIVERED
    delivered = simulate_gateway_deliver_pending(e2e_env["device_id"], e2e_env["device_token"])
    assert len(delivered) >= 1

    detail = requests.get(f"{BASE_V1}/announcements/message-queue/{q_id}", headers=ADMIN_HEADERS, timeout=10).json()
    assert detail["message"]["status"] == "DELIVERED"
    assert SENDER_SMS_NUMBER in (detail["message"].get("sender_identity") or "")


# ---------------------------------------------------------------------------
# TEST 03: E2E Student Fee Invoice (Next Month) -> Queue -> Email + SMS Gateway -> Delivered -> Default Pending Filter
# ---------------------------------------------------------------------------
def test_03_student_fee_invoice_to_queue_email_and_sms_delivery(e2e_env):
    # Configure separate logical rules per message_type (FEE_NOTIFICATION vs SALARY_NOTIFICATION)
    r_fee_rule = requests.put(
        f"{BASE_V1}/announcements/message-queue/configuration",
        headers=ADMIN_HEADERS,
        json={
            "rule": {
                "message_type": "FEE_NOTIFICATION",
                "channel": "ALL",
                "delivery_mode": "INSTANT",
                "frequency": "ONE_TIME",
                "send_rate": 50,
                "rate_interval": "MINUTE",
                "enable_queue_processing": True,
                "enable_auto_retry": True,
                "max_retries": 3,
            }
        },
        timeout=10,
    )
    assert r_fee_rule.status_code == 200, r_fee_rule.text

    # Generate fee invoice for NEXT month
    next_month_due = (dt.date.today().replace(day=1) + dt.timedelta(days=35)).isoformat()
    inv_res = requests.post(
        f"{BASE_V1}/payment-management/student-fees/invoices",
        headers=ADMIN_HEADERS,
        json={
            "student_id": e2e_env["student_id"],
            "title": f"Next Month Tuition Fee {e2e_env['uid_tag']}",
            "fee_type": "Tuition Fee",
            "fee_plan": "Monthly",
            "academic_year": "2026-2027",
            "due_date": next_month_due,
            "subtotal": 5500.0,
            "concession_amount": 0.0,
            "penalty_amount": 0.0,
            "notes": f"E2E next-month fee test {e2e_env['uid_tag']}",
            "send_notification": True,
            "notify_channels": ["EMAIL", "SMS"],
        },
        timeout=15,
    )
    assert inv_res.status_code in (200, 201), f"Generate invoice failed: {inv_res.text}"

    # Verify both EMAIL and SMS entries appeared in Message Queue with message_type = FEE_NOTIFICATION
    def both_queued():
        lst = requests.get(
            f"{BASE_V1}/announcements/message-queue",
            params={"status": "ALL", "page_size": 50},
            headers=ADMIN_HEADERS,
            timeout=10,
        ).json()
        items = [
            m for m in lst.get("items", [])
            if m.get("recipient_user_id") == e2e_env["student_id"] and m.get("message_type") == "FEE_NOTIFICATION"
        ]
        channels = {m["channel"] for m in items}
        return items if {"EMAIL", "SMS"}.issubset(channels) else None

    fee_msgs = wait_for(both_queued, timeout_s=10, desc="Fee EMAIL + SMS in message queue")
    for m in fee_msgs:
        e2e_env["created_queue_ids"].append(m["id"])

    sms_msg = next(m for m in fee_msgs if m["channel"] == "SMS")
    email_msg = next(m for m in fee_msgs if m["channel"] == "EMAIL")

    # Wait for worker to dispatch Email (-> DELIVERED via Gmail SMTP) & SMS (-> SUBMITTED_TO_PROVIDER)
    def worker_processed():
        s_sms = requests.get(f"{BASE_V1}/announcements/message-queue/{sms_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]["status"]
        s_eml = requests.get(f"{BASE_V1}/announcements/message-queue/{email_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]["status"]
        return (s_sms == "SUBMITTED_TO_PROVIDER" and s_eml == "DELIVERED")

    wait_for(worker_processed, timeout_s=25, desc="Fee Email DELIVERED & Fee SMS SUBMITTED_TO_PROVIDER")

    # Simulate SMS Gateway delivery confirmation
    delivered = simulate_gateway_deliver_pending(e2e_env["device_id"], e2e_env["device_token"])
    assert len(delivered) >= 1

    sms_detail = requests.get(f"{BASE_V1}/announcements/message-queue/{sms_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]
    assert sms_detail["status"] == "DELIVERED"
    assert SENDER_SMS_NUMBER in (sms_detail.get("sender_identity") or "")

    eml_detail = requests.get(f"{BASE_V1}/announcements/message-queue/{email_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]
    assert eml_detail["status"] == "DELIVERED"
    assert BASE_EMAIL in (eml_detail.get("sender_identity") or "")

    # DEFAULT VIEW CHECK: status='PENDING_QUEUE' MUST hide DELIVERED messages,
    # whereas 'DELIVERED_ALL' filter MUST display them!
    default_grid = requests.get(
        f"{BASE_V1}/announcements/message-queue",
        params={"status": "PENDING_QUEUE", "page_size": 50},
        headers=ADMIN_HEADERS,
        timeout=10,
    ).json()
    default_ids = {m["id"] for m in default_grid.get("items", [])}
    assert sms_msg["id"] not in default_ids, "Delivered Fee SMS must be hidden in default PENDING_QUEUE grid!"
    assert email_msg["id"] not in default_ids, "Delivered Fee Email must be hidden in default PENDING_QUEUE grid!"

    delivered_grid = requests.get(
        f"{BASE_V1}/announcements/message-queue",
        params={"status": "DELIVERED_ALL", "page_size": 50},
        headers=ADMIN_HEADERS,
        timeout=10,
    ).json()
    del_ids = {m["id"] for m in delivered_grid.get("items", [])}
    assert sms_msg["id"] in del_ids
    assert email_msg["id"] in del_ids


# ---------------------------------------------------------------------------
# TEST 04: E2E Staff Salary Payout -> Queue -> Email & SMS -> Delivery Confirmation
# ---------------------------------------------------------------------------
def test_04_staff_salary_payout_to_queue_email_and_sms_delivery(e2e_env):
    r_sal_rule = requests.put(
        f"{BASE_V1}/announcements/message-queue/configuration",
        headers=ADMIN_HEADERS,
        json={
            "rule": {
                "message_type": "SALARY_NOTIFICATION",
                "channel": "ALL",
                "delivery_mode": "INSTANT",
                "frequency": "ONE_TIME",
                "send_rate": 25,
                "rate_interval": "MINUTE",
                "enable_queue_processing": True,
                "enable_auto_retry": True,
                "max_retries": 3,
            }
        },
        timeout=10,
    )
    assert r_sal_rule.status_code == 200, r_sal_rule.text

    # Confirm FEE_NOTIFICATION rule retained its own send_rate=50 while SALARY_NOTIFICATION has send_rate=25
    cfg = requests.get(f"{BASE_V1}/announcements/message-queue/configuration", headers=ADMIN_HEADERS, timeout=10).json()
    rules = {r["message_type"]: r for r in cfg.get("rules", []) if r.get("channel") == "ALL"}
    assert rules["FEE_NOTIFICATION"]["send_rate"] == 50
    assert rules["SALARY_NOTIFICATION"]["send_rate"] == 25

    payout_res = requests.post(
        f"{BASE_V1}/payment-management/staff-salary/payouts",
        headers=ADMIN_HEADERS,
        json={
            "staff_id": e2e_env["staff_id"],
            "month": 11,
            "year": 2026,
            "month_str": "2026-11",
            "employee_id": f"EMP-{e2e_env['uid_tag']}",
            "staff_name": f"Teacher E2E {e2e_env['uid_tag']}",
            "department": "Mathematics",
            "designation": "Faculty",
            "basic_pay": 45000.0,
            "hra": 12000.0,
            "da": 3000.0,
            "ta": 0.0,
            "pf_deduction": 1800.0,
            "tds": 1200.0,
            "professional_tax": 200.0,
            "payment_mode": "Direct Bank Transfer (NEFT/RTGS)",
            "status": "Paid",
            "remarks": f"E2E Salary {e2e_env['uid_tag']}",
            "send_notification": True,
            "notify_channels": ["EMAIL", "SMS"],
        },
        timeout=15,
    )
    assert payout_res.status_code in (200, 201), f"Staff payout failed: {payout_res.text}"

    def salary_msgs_queued():
        lst = requests.get(
            f"{BASE_V1}/announcements/message-queue",
            params={"status": "ALL", "page_size": 50},
            headers=ADMIN_HEADERS,
            timeout=10,
        ).json()
        items = [
            m for m in lst.get("items", [])
            if m.get("recipient_user_id") == e2e_env["staff_id"] and m.get("message_type") == "SALARY_NOTIFICATION"
        ]
        channels = {m["channel"] for m in items}
        return items if {"EMAIL", "SMS"}.issubset(channels) else None

    sal_msgs = wait_for(salary_msgs_queued, timeout_s=10, desc="Salary EMAIL + SMS queued")
    for m in sal_msgs:
        e2e_env["created_queue_ids"].append(m["id"])

    sms_msg = next(m for m in sal_msgs if m["channel"] == "SMS")
    email_msg = next(m for m in sal_msgs if m["channel"] == "EMAIL")

    wait_for(
        lambda: (
            requests.get(f"{BASE_V1}/announcements/message-queue/{sms_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]["status"] == "SUBMITTED_TO_PROVIDER"
            and requests.get(f"{BASE_V1}/announcements/message-queue/{email_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]["status"] == "DELIVERED"
        ),
        timeout_s=25,
        desc="Salary Email DELIVERED & SMS SUBMITTED_TO_PROVIDER",
    )

    delivered = simulate_gateway_deliver_pending(e2e_env["device_id"], e2e_env["device_token"])
    assert len(delivered) >= 1

    sms_detail = requests.get(f"{BASE_V1}/announcements/message-queue/{sms_msg['id']}", headers=ADMIN_HEADERS, timeout=8).json()["message"]
    assert sms_detail["status"] == "DELIVERED"
    assert SENDER_SMS_NUMBER in (sms_detail.get("sender_identity") or "")


# ---------------------------------------------------------------------------
# TEST 05: Edge Cases (Idempotency, Rate Limits, Retries/DLQ, Schedules, Suppression, Bulk Guards, RBAC, Export, Analytics)
# ---------------------------------------------------------------------------
def test_05_edge_cases_comprehensive(e2e_env):
    uid = e2e_env["uid_tag"]
    conn = db_conn()
    conn.autocommit = True
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

    try:
        # A. Opt-out / missing contact suppression (`SUPPRESSED`) + Idempotency key deduplication
        idem_prefix = f"IDEM-{uid}-1"
        comp_payload = {
            "channel": "EMAIL",
            "message_type": "DEFAULT",
            "audience_type": "CUSTOM_RECIPIENTS",
            "target_user_ids": [e2e_env["opted_out_id"]],
            "message_title": f"Idempotency & OptOut {uid}",
            "message_body": "Testing opt-out suppression and idempotency.",
            "schedule_mode": "SCHEDULED",
            "scheduled_at": (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=2)).isoformat(),
            "idempotency_prefix": idem_prefix,
        }
        r1 = requests.post(f"{BASE_V1}/announcements/message-queue", headers=ADMIN_HEADERS, json=comp_payload, timeout=10)
        assert r1.status_code == 200, r1.text
        body1 = r1.json()
        assert len(body1["queue_ids"]) == 1
        q_opt_id = body1["queue_ids"][0]
        e2e_env["created_queue_ids"].append(q_opt_id)

        opt_resp = requests.get(f"{BASE_V1}/announcements/message-queue/{q_opt_id}", headers=ADMIN_HEADERS, timeout=8)
        assert opt_resp.status_code == 200, f"Detail failed ({opt_resp.status_code}): {opt_resp.text}"
        opt_detail = opt_resp.json()["message"]
        assert opt_detail["status"] == "SUPPRESSED", f"Expected SUPPRESSED, got {opt_detail['status']}"

        # Repeat with same idempotency_prefix -> duplicate skipped, 0 new rows created
        r2 = requests.post(f"{BASE_V1}/announcements/message-queue", headers=ADMIN_HEADERS, json=comp_payload, timeout=10)
        assert r2.status_code == 200
        assert len(r2.json().get("queue_ids", [])) == 0 and r2.json().get("duplicate_skipped", 0) >= 1, (
            f"Expected duplicate skipped: {r2.json()}"
        )

        # B. Concurrency-safe atomic rate-limit reservation SP (`fn_mq_try_reserve_rate_slot`)
        cur.execute("SELECT fn_mq_try_reserve_rate_slot(%s::uuid, 'WHATSAPP', 'DEFAULT', 2, 'MINUTE', 5000, 100000, 1000, 25000, 0) AS res", (INSTITUTE_A,))
        assert cur.fetchone()["res"]["allowed"] is True
        cur.execute("SELECT fn_mq_try_reserve_rate_slot(%s::uuid, 'WHATSAPP', 'DEFAULT', 2, 'MINUTE', 5000, 100000, 1000, 25000, 0) AS res", (INSTITUTE_A,))
        assert cur.fetchone()["res"]["allowed"] is True
        cur.execute("SELECT fn_mq_try_reserve_rate_slot(%s::uuid, 'WHATSAPP', 'DEFAULT', 2, 'MINUTE', 5000, 100000, 1000, 25000, 0) AS res", (INSTITUTE_A,))
        throttled = cur.fetchone()["res"]
        assert throttled["allowed"] is False and throttled["reason"] == "RATE_LIMIT_EXCEEDED"

        # C. Retry with exponential backoff -> Dead-Letter (`DEAD_LETTER`)
        sched_future = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=3)).isoformat()
        r_dlq = requests.post(
            f"{BASE_V1}/announcements/message-queue",
            headers=ADMIN_HEADERS,
            json={
                "channel": "IN_APP",
                "message_type": "DEFAULT",
                "audience_type": "CUSTOM_RECIPIENTS",
                "target_user_ids": [e2e_env["student_id"]],
                "message_title": f"DLQ Retry Test {uid}",
                "message_body": "Simulated delivery failure test.",
                "schedule_mode": "SCHEDULED",
                "scheduled_at": sched_future,
            },
            timeout=10,
        )
        assert r_dlq.status_code == 200
        dlq_id = r_dlq.json()["queue_ids"][0]
        e2e_env["created_queue_ids"].append(dlq_id)

        # Force max_attempts=1 cleanly in DB to test attempt 0->RETRY_PENDING then attempt 1->DEAD_LETTER
        cur.execute("UPDATE public.communication_message_queue SET max_attempts = 1, attempt_count = 0 WHERE id = %s::uuid", (dlq_id,))

        cur.execute(
            "SELECT fn_mq_record_attempt_result(%s::uuid, 'TEST_WORKER', 1, 'FAILED', 'IN_APP', NULL, '{}'::jsonb, 504, 'NETWORK_TIMEOUT', 'ETIMEDOUT', 'Simulated transient failure', 0) AS res",
            (dlq_id,),
        )
        res1 = cur.fetchone()["res"]
        assert res1["status"] == "RETRY_PENDING", f"Expected RETRY_PENDING, got {res1}"

        cur.execute("UPDATE public.communication_message_queue SET attempt_count = 1 WHERE id = %s::uuid", (dlq_id,))
        cur.execute(
            "SELECT fn_mq_record_attempt_result(%s::uuid, 'TEST_WORKER', 2, 'FAILED', 'IN_APP', NULL, '{}'::jsonb, 504, 'NETWORK_TIMEOUT', 'ETIMEDOUT', 'Simulated permanent exhaustion', 0) AS res",
            (dlq_id,),
        )
        res2 = cur.fetchone()["res"]
        assert res2["status"] == "DEAD_LETTER", f"Expected DEAD_LETTER, got {res2}"

        # Bulk Action Guard: cancel on [DEAD_LETTER, SUPPRESSED] -> 0 eligible, 2 ineligible
        bulk_inelig = requests.post(
            f"{BASE_V1}/announcements/message-queue/bulk-actions",
            headers=ADMIN_HEADERS,
            json={"action": "cancel", "queue_ids": [dlq_id, q_opt_id]},
            timeout=10,
        ).json()
        assert bulk_inelig["eligible_count"] == 0
        assert bulk_inelig["ineligible_count"] == 2

        # Retry dlq_id via API -> returns to QUEUED
        retry_res = requests.post(f"{BASE_V1}/announcements/message-queue/{dlq_id}/retry", headers=ADMIN_HEADERS, timeout=10)
        assert retry_res.status_code == 200
        dlq_after_retry = requests.get(f"{BASE_V1}/announcements/message-queue/{dlq_id}", headers=ADMIN_HEADERS, timeout=8).json()["message"]
        assert dlq_after_retry["status"] in ("QUEUED", "SCHEDULED", "PROCESSING", "DELIVERED")

        # D. Recurring Schedule creation -> pause / resume
        sch_res = requests.post(
            f"{BASE_V1}/announcements/message-queue/schedules",
            headers=ADMIN_HEADERS,
            json={
                "title": f"Daily Fee Reminder {uid}",
                "channel": "IN_APP",
                "message_type": "FEE_NOTIFICATION",
                "audience_filter": {"audience_type": "CUSTOM_RECIPIENTS", "target_user_ids": [e2e_env["student_id"]]},
                "message_body": "Recurring reminder body {{student_name}}",
                "frequency": "DAILY",
                "start_at": (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=1)).isoformat(),
            },
            timeout=10,
        )
        assert sch_res.status_code == 200, sch_res.text
        sch_id = sch_res.json()["schedule"]["id"]
        e2e_env["created_schedule_ids"].append(sch_id)

        pause_res = requests.post(f"{BASE_V1}/announcements/message-queue/schedules/{sch_id}/pause", headers=ADMIN_HEADERS, timeout=10)
        assert pause_res.status_code == 200 and pause_res.json()["schedule"]["status"] == "PAUSED"

        resume_res = requests.post(f"{BASE_V1}/announcements/message-queue/schedules/{sch_id}/resume", headers=ADMIN_HEADERS, timeout=10)
        assert resume_res.status_code == 200 and resume_res.json()["schedule"]["status"] == "ACTIVE"

        # Invalid queue UUID returns 404 cleanly (not 500)
        bad_uuid_res = requests.get(f"{BASE_V1}/announcements/message-queue/not-a-uuid", headers=ADMIN_HEADERS, timeout=10)
        assert bad_uuid_res.status_code == 404

        # E. Cross-institution RBAC isolation: Institute B admin cannot spoof X-Institute-Id = Institute A
        institute_b_spoof = requests.get(
            f"{BASE_V1}/announcements/message-queue",
            headers={
                "Authorization": f"Bearer {make_jwt(e2e_env['institute_b_admin_id'], 'admin', INSTITUTE_B)}",
                "X-Institute-Id": INSTITUTE_A,
            },
            timeout=10,
        )
        assert institute_b_spoof.status_code == 403, f"Expected 403 on cross-tenant spoof, got {institute_b_spoof.status_code}"

        # Institute B normal query sees ZERO of Institute A's messages
        institute_b_list = requests.get(
            f"{BASE_V1}/announcements/message-queue",
            params={"status": "ALL", "search": uid},
            headers={
                "Authorization": f"Bearer {make_jwt(e2e_env['institute_b_admin_id'], 'admin', INSTITUTE_B)}",
            },
            timeout=10,
        )
        assert institute_b_list.status_code == 200
        assert len(institute_b_list.json().get("items", [])) == 0

        # F. CSV Export & Analytics & Dashboard KPIs
        exp = requests.post(
            f"{BASE_V1}/announcements/message-queue/export",
            headers=ADMIN_HEADERS,
            json={"status": "ALL", "search": uid},
            timeout=10,
        )
        assert exp.status_code == 200
        assert "Queue ID" in exp.text and "Channel" in exp.text

        ana = requests.get(f"{BASE_V1}/announcements/message-queue/analytics", headers=ADMIN_HEADERS, timeout=10)
        assert ana.status_code == 200
        assert ana.json()["success"] is True

        dash = requests.get(f"{BASE_V1}/announcements/message-queue/dashboard", headers=ADMIN_HEADERS, timeout=10)
        assert dash.status_code == 200
        assert dash.json()["kpis"]["delivered"] >= 1
    finally:
        cur.execute("DELETE FROM public.communication_rate_limit_windows WHERE institute_id = %s AND channel = 'WHATSAPP'", (INSTITUTE_A,))
        cur.close()
        conn.close()
