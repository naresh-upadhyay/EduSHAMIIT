"""End-to-End & Integration Regression Suite for EduSHAMIIT Backend Bug Fixes."""

from __future__ import annotations

import io
import os
import re
import secrets
import sys
import uuid
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient
from jose import jwt

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

os.environ.setdefault("TESTING", "1")

from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_one_sync, exec_sql_sync  # noqa: E402


def _make_admin_headers() -> tuple[dict[str, str], str]:
    row = exec_one_sync(
        "SELECT id::text AS id, institute_id::text AS institute_id, email, role FROM public.profiles WHERE LOWER(role) = 'super_admin' AND LOWER(status) = 'active' LIMIT 1;"
    )
    assert row and row.get("id"), "No active super_admin profile in test DB"
    tok = jwt.encode(
        {
            "sub": row["id"],
            "role": "authenticated",
            "aud": "authenticated",
            "exp": int((datetime.now(timezone.utc) + timedelta(hours=1)).timestamp()),
        },
        settings.SUPABASE_JWT_SECRET,
        algorithm="HS256",
    )
    return {"Authorization": f"Bearer {tok}"}, row["institute_id"]


def test_edu_system_config_favicon_upload_and_live_chat_and_recruitment(monkeypatch):
    suffix = secrets.token_hex(4)
    hdrs, inst_id = _make_admin_headers()

    class _FakeResp:
        status_code = 200
        text = '{"Key":"avatars/system/favicon.png"}'

    class _FakeHttpxClient:
        def __init__(self, *a, **kw):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def post(self, url, headers=None, content=None):
            assert headers.get("Content-Type") in ("image/png", "image/x-icon", "image/jpeg")
            assert headers.get("x-upsert") == "true"
            return _FakeResp()

    monkeypatch.setattr("app.api.system_config.httpx.AsyncClient", _FakeHttpxClient)

    rule_id = None
    otp_email = f"edu_vis_{suffix}@example.com"
    captured_otp: dict[str, str] = {}

    class _FakeEmail:
        email_from = "support@edushamiit.com"

        def send_email(self, to_email: str, subject: str, html_content: str, **_kw):
            m = re.search(r"(\d{6})", html_content)
            if m:
                captured_otp[to_email.lower()] = m.group(1)
            return True

        def send_interview_scheduled_email(self, **_kw):
            return True

        def send_interviewer_interview_scheduled_email(self, **_kw):
            return True

    monkeypatch.setattr("app.services.email_service.get_email_service", lambda: _FakeEmail())
    monkeypatch.setattr("app.api.recruitment.get_email_service", lambda: _FakeEmail())

    try:
        with TestClient(app) as client:
            # 1. BUG 8: Favicon upload handles PNG & ICO magic bytes cleanly without 502
            up_png = client.post(
                "/api/admin/system-config/upload?file_type=favicon",
                headers=hdrs,
                files={"file": ("favicon.png", io.BytesIO(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00"), "image/png")},
            )
            assert up_png.status_code == 200, up_png.text
            assert "/storage/v1/object/public/avatars/system/favicon_" in up_png.json()["data"]["url"]

            # 2. BUG 9 & 10: Live Chat lookups include antigravity-cli & agents roster has zero duplicate profiles
            lk = client.get("/api/live-chat/admin/lookups", headers=hdrs)
            assert lk.status_code == 200, lk.text
            models = [m["model_name"] for m in (lk.json().get("ai_models") or [])]
            assert "antigravity-cli" in models, f"Expected antigravity-cli in models: {models}"

            ag = client.get("/api/live-chat/admin/agents", headers=hdrs)
            assert ag.status_code == 200, ag.text
            pids = [str(s["profile_id"]) for s in (ag.json().get("institute_staff") or [])]
            assert len(pids) == len(set(pids)), f"Duplicate staff rows in EduSHAMIIT live-chat/admin/agents: {pids}"

            # 3. BUG 11: Live Chat Automation Engine rules + logs endpoints
            r_post = client.post(
                "/api/live-chat/admin/automation-rules",
                headers=hdrs,
                json={
                    "rule_name": f"Edu Rule {suffix}",
                    "description": "Admissions auto-reply",
                    "trigger_event": "ON_VISITOR_MESSAGE",
                    "execution_order": 10,
                    "is_active": True,
                    "condition_json": {"keywords": ["admission", "fees"]},
                    "action_json": {"tag": "ADMISSIONS", "priority": "High"},
                },
            )
            assert r_post.status_code == 200, r_post.text
            rule_id = r_post.json()["data"]["id"]

            r_logs = client.get("/api/live-chat/admin/automation-logs", headers=hdrs)
            assert r_logs.status_code == 200, r_logs.text

            # 4. BUG 2: Public visitor OTP send & verify
            s_otp = client.post("/api/live-chat/public/send-otp", json={"channel": "email", "target_value": otp_email, "institute_id": inst_id})
            assert s_otp.status_code == 200, s_otp.text
            v_otp = client.post("/api/live-chat/public/verify-otp", json={"channel": "email", "target_value": otp_email, "otp_code": captured_otp[otp_email]})
            assert v_otp.status_code == 200 and v_otp.json()["data"]["verified"] is True

            # 5. BUG 7: HR interviewers deduplication + interview scheduling (including platform_users panelist)
            iv = client.get(f"/api/recruitment/interviewers?institute_id={inst_id}", headers=hdrs)
            assert iv.status_code == 200, iv.text
            iv_ids = [str(r["id"]) for r in (iv.json().get("data") or [])]
            assert len(iv_ids) == len(set(iv_ids)), f"Duplicate interviewers in EduSHAMIIT: {iv_ids}"

            pu_row = exec_one_sync(
                "SELECT id::text AS id FROM public.platform_users WHERE deleted_at IS NULL LIMIT 1;"
            )
            panel_id = pu_row["id"] if pu_row and pu_row.get("id") else iv_ids[0]

            job_id = str(uuid.uuid4())
            cand_id = str(uuid.uuid4())
            app_id = str(uuid.uuid4())
            itw_id = None
            try:
                exec_sql_sync(
                    "INSERT INTO public.recruitment_jobs (id, institute_id, job_title, job_code, slug, department, publishing_status) VALUES (%s::uuid, %s::uuid, %s, %s, %s, 'Academics', 'Active');",
                    (job_id, inst_id, f"Edu Lecturer {suffix}", f"EDUJOB-{suffix.upper()}", f"edu-lecturer-{suffix}"),
                    fetch=False,
                )
                exec_sql_sync(
                    "INSERT INTO public.recruitment_candidates (id, institute_id, candidate_code, full_name, email, phone) VALUES (%s::uuid, %s::uuid, %s, %s, %s, '+919900011999');",
                    (cand_id, inst_id, f"EDUCND-{suffix.upper()}", f"Edu Candidate {suffix}", f"educand_{suffix}@example.com"),
                    fetch=False,
                )
                exec_sql_sync(
                    "INSERT INTO public.recruitment_applications (id, institute_id, candidate_id, job_id, current_stage) VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, 'Applied');",
                    (app_id, inst_id, cand_id, job_id),
                    fetch=False,
                )
                sch = client.post(
                    f"/api/recruitment/interviews?institute_id={inst_id}",
                    headers=hdrs,
                    json={
                        "application_id": app_id,
                        "interview_round": "Demo Class Round",
                        "scheduled_date": (date.today() + timedelta(days=2)).isoformat(),
                        "scheduled_time_start": "10:30:00",
                        "scheduled_time_end": "11:15:00",
                        "mode": "Online",
                        "meeting_link_or_location": "https://meet.shamiit.com/edu-test",
                        "interviewer_id": panel_id,
                        "panel_member_ids": [panel_id],
                        "notes": "Demo lesson evaluation",
                    },
                )
                assert sch.status_code == 200, sch.text
                itw_id = sch.json()["data"]["id"]
                assert sch.json().get("email_sent") is True
            finally:
                if itw_id:
                    exec_sql_sync("DELETE FROM public.recruitment_interview_panel WHERE interview_id = %s::uuid;", (itw_id,), fetch=False)
                    exec_sql_sync("DELETE FROM public.recruitment_interviews WHERE id = %s::uuid;", (itw_id,), fetch=False)
                exec_sql_sync("DELETE FROM public.recruitment_stage_history WHERE application_id = %s::uuid;", (app_id,), fetch=False)
                exec_sql_sync("DELETE FROM public.recruitment_applications WHERE id = %s::uuid;", (app_id,), fetch=False)
                exec_sql_sync("DELETE FROM public.recruitment_candidates WHERE id = %s::uuid;", (cand_id,), fetch=False)
                exec_sql_sync("DELETE FROM public.recruitment_jobs WHERE id = %s::uuid;", (job_id,), fetch=False)
    finally:
        if rule_id:
            exec_sql_sync("DELETE FROM public.live_chat_automation_rules WHERE id = %s::uuid;", (rule_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.live_chat_visitor_otps WHERE LOWER(target_value) = LOWER(%s);", (otp_email,), fetch=False)
