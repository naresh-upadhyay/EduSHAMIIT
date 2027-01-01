"""
End-to-End Test Suite for Streaming Backup Memory Safety & 502 Crash-Loop Prevention (EduSHAMIIT).
All synthetic test rows & backup files are cleaned up deterministically in finally.
"""

from __future__ import annotations

import os
import secrets
import shutil
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient
from jose import jwt

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

os.environ.setdefault("TESTING", "1")

import app.services.backup_restore_service as bkp_svc  # noqa: E402
from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_one_sync, exec_sql_sync  # noqa: E402


def test_edu_backup_scheduler_preclaim_and_streaming_integrity_e2e(monkeypatch):
    suffix = secrets.token_hex(4)
    inst_id = str(uuid.uuid4())
    user_id = str(uuid.uuid4())
    doc_id = str(uuid.uuid4())
    ver_id = str(uuid.uuid4())
    sched_id = str(uuid.uuid4())
    backup_dir = os.path.join(bkp_svc.BACKUP_ROOT_DIR, inst_id)
    email = f"edu_bkp_{suffix}@example.com"
    pw = f"EduBkp#{suffix}!"

    try:
        exec_sql_sync(
            """
            INSERT INTO public.institutes (id, name, institute_code, institute_email, phone, subscription_status, module_toggles)
            VALUES (%s::uuid, %s, %s, %s, '+919900010998', 'active', '{}'::jsonb);

            INSERT INTO auth.users (
                id, instance_id, aud, role, email, encrypted_password,
                email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                created_at, updated_at, is_sso_user, confirmation_token, email_change,
                email_change_token_new, recovery_token
            )
            VALUES (
                %s::uuid, '00000000-0000-0000-0000-000000000000',
                'authenticated', 'authenticated', %s, crypt(%s, gen_salt('bf')),
                NOW(), '{"provider": "email", "providers": ["email"]}'::jsonb,
                '{"full_name": "Edu Backup Admin", "email_verified": true}'::jsonb,
                NOW(), NOW(), FALSE, '', '', '', ''
            );

            INSERT INTO auth.identities (
                id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
            )
            VALUES (
                %s::uuid, %s::uuid, %s::text,
                jsonb_build_object('sub', %s::text, 'email', %s::text),
                'email', NOW(), NOW(), NOW()
            );

            INSERT INTO public.profiles (id, institute_id, user_id, full_name, email, role, department)
            VALUES (%s::uuid, %s::uuid, %s, 'Edu Backup Admin', %s, 'super_admin', 'Administration');

            INSERT INTO public.user_documents (id, institute_id, owner_id, created_by, title, file_type)
            VALUES (%s::uuid, %s, %s::uuid, %s::uuid, 'Edu Large Stream Doc', 'docx');

            INSERT INTO public.document_versions (
                id, document_id, version_number, file_url, file_name, file_size, content_snapshot, uploaded_by_id, storage_driver
            )
            VALUES (
                %s::uuid, %s::uuid, 1,
                '/assets/documents/' || %s || '/sample.pdf',
                'sample.pdf', 1500050,
                jsonb_build_object('html', repeat('B', 1500000), 'url', '/assets/documents/' || %s || '/sample.pdf')::text,
                %s::uuid, 'local'
            );

            INSERT INTO public.institute_backup_schedules (
                id, institute_id, is_enabled, frequency, run_hour_utc, run_minute_utc, next_run_at, destination_mode
            )
            VALUES (%s::uuid, %s::uuid, TRUE, 'daily', 2, 0, NOW() - INTERVAL '2 hours', 'server');
            """,
            (
                inst_id, f"Edu Bkp Stream Inst {suffix}", f"EBKS-{suffix.upper()}", email,
                user_id, email, pw,
                user_id, user_id, user_id, user_id, email,
                user_id, inst_id, f"EBADM-{suffix}", email,
                doc_id, inst_id, user_id, user_id,
                ver_id, doc_id, inst_id, inst_id, user_id,
                sched_id, inst_id,
            ),
            fetch=False,
        )

        paused_real = exec_sql_sync(
            """
            UPDATE public.institute_backup_schedules
            SET is_enabled = FALSE
            WHERE id <> %s::uuid AND is_enabled = TRUE AND (next_run_at IS NULL OR next_run_at <= NOW())
            RETURNING id::text AS id;
            """,
            (sched_id,),
            fetch=True,
        ) or []
        paused_ids = [r["id"] for r in paused_real]

        try:
            orig_create = bkp_svc.create_institute_backup_sync
            observed_preclaim = {}

            def _failing_create(**kwargs):
                row = exec_one_sync(
                    "SELECT last_status, (next_run_at > NOW() + INTERVAL '20 minutes') AS future_lease FROM public.institute_backup_schedules WHERE id = %s::uuid;",
                    (sched_id,),
                )
                observed_preclaim.update(row or {})
                raise RuntimeError("simulated worker interruption")

            monkeypatch.setattr(bkp_svc, "create_institute_backup_sync", _failing_create)
            bkp_svc.run_due_scheduled_backups_sync()
            assert observed_preclaim.get("last_status") == "running"
            assert observed_preclaim.get("future_lease") is True

            after_fail = exec_one_sync(
                "SELECT last_status, (next_run_at > NOW() + INTERVAL '50 minutes') AS backed_off FROM public.institute_backup_schedules WHERE id = %s::uuid;",
                (sched_id,),
            )
            assert after_fail and str(after_fail["last_status"]).startswith("failed:")
            assert after_fail["backed_off"] is True

            monkeypatch.setattr(bkp_svc, "create_institute_backup_sync", orig_create)
        finally:
            if paused_ids:
                exec_sql_sync(
                    "UPDATE public.institute_backup_schedules SET is_enabled = TRUE WHERE id = ANY(%s::uuid[]);",
                    (paused_ids,),
                    fetch=False,
                )

        rec = bkp_svc.create_institute_backup_sync(
            institute_id=inst_id,
            created_by=user_id,
            backup_type="manual",
            destination_mode="server",
            content_mode="database_only",
            notes="Edu E2E streaming verification",
        )
        assert rec and rec.get("id")
        file_path = rec.get("file_path")
        assert file_path and os.path.isfile(file_path)

        ver_res = bkp_svc.verify_backup_record_sync(str(rec["id"]), verifier_user_id=user_id)
        assert ver_res["verified"] is True, ver_res

        with open(file_path, "rb") as f:
            raw_b = f.read()
        insp = bkp_svc.inspect_backup_bytes_sync(raw_b, target_institute_id=inst_id)
        assert insp["checksum_valid"] is True
        assert insp["manifest"].get("payload_hash_algo") == "streaming_section_sha256_v1"

        rst = bkp_svc.restore_institute_backup_sync(
            raw_bytes=raw_b,
            caller_user_id=user_id,
            target_institute_id=inst_id,
            restore_mode="merge_upsert",
            create_safety_snapshot=False,
            source_backup_id=str(rec["id"]),
        )
        assert rst["success"] is True and rst["total_rows_restored"] >= 3

        now_dt = datetime.now(timezone.utc)
        tok = jwt.encode(
            {
                "sub": user_id,
                "email": email,
                "role": "authenticated",
                "aud": "authenticated",
                "institute_id": inst_id,
                "iat": int(now_dt.timestamp()),
                "exp": int((now_dt + timedelta(hours=1)).timestamp()),
                "user_metadata": {"role": "super_admin"},
            },
            settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET,
            algorithm="HS256",
        )
        with TestClient(app) as client:
            dl = client.get(
                f"/api/admin/system-config/backups/{rec['id']}/download?institute_id={inst_id}",
                headers={"Authorization": f"Bearer {tok}", "X-Institute-Id": inst_id},
            )
            assert dl.status_code == 200, dl.text
            assert dl.content[:2] == b"\x1f\x8b"
    finally:
        try:
            shutil.rmtree(backup_dir, ignore_errors=True)
        except Exception:
            pass
        try:
            exec_sql_sync(
                """
                DELETE FROM public.institute_backup_archives WHERE institute_id = %s::uuid;
                DELETE FROM public.institute_backup_schedules WHERE id = %s::uuid;
                DELETE FROM public.document_versions WHERE id = %s::uuid;
                DELETE FROM public.user_documents WHERE id = %s::uuid;
                DELETE FROM public.profiles WHERE id = %s::uuid;
                DELETE FROM public.institutes WHERE id = %s::uuid;
                DELETE FROM auth.identities WHERE user_id = %s::uuid;
                DELETE FROM auth.users WHERE id = %s::uuid;
                """,
                (inst_id, sched_id, ver_id, doc_id, user_id, inst_id, user_id, user_id),
                fetch=False,
            )
        except Exception:
            pass
