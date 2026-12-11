import gzip
import hashlib
import hmac
import json
import os
import sys
import uuid

from fastapi.testclient import TestClient

import app.middleware.auth as _auth_mod
from app.main import app
from app.services.db_pool import exec_sql_sync


def _make_super_admin(institute_id: str, user_id: str):
    return {
        "id": user_id,
        "institute_id": institute_id,
        "email": "dr.admin@edushamiit.local",
        "role": "super_admin",
        "full_name": "DR Super Admin",
        "permissions": ["*"],
        "is_platform_admin": True,
        "is_system_root": True,
    }


def run_suite():
    dr_institute_id = str(uuid.uuid4())
    other_institute_id = None
    existing_institutes = exec_sql_sync("SELECT id::text AS id FROM public.institutes ORDER BY created_at ASC LIMIT 1;")
    if existing_institutes:
        other_institute_id = existing_institutes[0]["id"]

    # Pick an existing user id for FK references or create an isolated institute row
    urows = exec_sql_sync("SELECT id::text AS id FROM public.profiles ORDER BY created_at ASC LIMIT 1;")
    actor_uid = urows[0]["id"] if urows else str(uuid.uuid4())

    def fake_user_factory():
        return _make_super_admin(dr_institute_id, actor_uid)

    async def fake_current_user_optional(request=None):
        return fake_user_factory()

    orig_opt = _auth_mod.get_current_user_optional
    _auth_mod.get_current_user_optional = fake_current_user_optional
    orig_overrides = dict(app.dependency_overrides)

    seen_deps = set()

    def _override_dependant(dependant):
        for d in getattr(dependant, "dependencies", []):
            fn = getattr(d, "call", None)
            if fn and fn not in seen_deps:
                seen_deps.add(fn)
                name = getattr(fn, "__name__", "")
                if (
                    "get_current_user" in name
                    or "require_perm" in name
                    or "permission" in name.lower()
                    or "current_user" in name
                    or "require_admin" in name
                    or "_dep" in name
                    or "_checker" in name
                ):
                    app.dependency_overrides[fn] = fake_user_factory
            _override_dependant(d)

    for route in app.routes:
        if hasattr(route, "dependant"):
            _override_dependant(route.dependant)

    # Clean up on exit
    backup_ids_created = []
    notice_id = str(uuid.uuid4())
    class_id = str(uuid.uuid4())
    webhook_id = None
    dr_institute_code = f"DR-{dr_institute_id[:6].upper()}"

    try:
        # 1. Seed isolated DR Test Institute + distinct rows (system_config, academic_classes, notices)
        exec_sql_sync(
            """
            INSERT INTO public.institutes (id, name, institute_code, institute_email)
            VALUES (%s::uuid, %s, %s, %s);
            """,
            (dr_institute_id, "Disaster Recovery Test Institute", dr_institute_code, f"{dr_institute_code.lower()}@test.edu"),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.system_configurations (
                institute_id, system_name, system_title, default_language,
                default_timezone, date_format, time_format,
                allow_new_registrations, maintenance_mode, multi_institution_support,
                data_anonymization, enable_two_factor, email_notifications, sms_notifications,
                auto_logout_minutes, session_timeout_minutes, login_page_message,
                advanced_settings
            )
            VALUES (
                %s::uuid, 'DR Test ERP', 'DR Recovery Title', 'English',
                '(UTC+05:30) Asia/Kolkata', 'May 24, 2025 (MMM DD, YYYY)', '12 Hour (hh:mm AM/PM)',
                TRUE, FALSE, TRUE,
                FALSE, TRUE, TRUE, TRUE,
                45, 180, 'DR Welcome Banner',
                '{"api_rate_limit_rpm": 555, "max_upload_mb": 120}'::jsonb
            );
            """,
            (dr_institute_id,),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.academic_classes (id, institute_id, name, code, academic_year, status)
            VALUES (%s::uuid, %s::uuid, 'DR Quantum Mechanics', %s, '2026-27', 'ACTIVE');
            """,
            (class_id, dr_institute_id, f"QM-{dr_institute_id[:4]}"),
            fetch=False,
        )
        exec_sql_sync(
            """
            INSERT INTO public.notices (id, institute_id, title, content, category)
            VALUES (%s::uuid, %s::uuid, 'DR Snapshot Marker Notice', 'Critical disaster recovery sentinel content', 'general');
            """,
            (notice_id, dr_institute_id),
            fetch=False,
        )

        # Seed xp_goals with 'null'::jsonb in NOT NULL bonus_conditions + live_broadcasts + broadcast_analytics_snapshots + Supabase Storage file + /app/assets file!
        exec_sql_sync(
            """
            INSERT INTO public.xp_goals (id, institute_id, title, description, bonus_conditions)
            VALUES (%s::uuid, %s::uuid, 'DR Null Jsonb Goal', 'Tests json literal null in NOT NULL column', 'null'::jsonb);
            """,
            (str(uuid.uuid4()), dr_institute_id),
            fetch=False,
        )
        lb_rows = exec_sql_sync(
            """
            INSERT INTO public.live_broadcasts (institute_id, broadcast_code, title, status)
            VALUES (%s::uuid, %s, 'DR Broadcast Test', 'ended')
            RETURNING id;
            """,
            (dr_institute_id, f"DRBC-{dr_institute_id[:6]}"),
        )
        lb_id = int(lb_rows[0]["id"])
        exec_sql_sync(
            """
            INSERT INTO public.broadcast_analytics_snapshots (broadcast_id, minute_mark, viewer_count)
            VALUES (%s, '00:05', 42);
            """,
            (lb_id,),
            fetch=False,
        )

        # Upload a real document to Supabase Storage + disk asset for this institute
        import httpx as _hx
        _sb_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
        _sk = os.environ.get("SUPABASE_SERVICE_ROLE_KEY") or os.environ.get("SERVICE_ROLE_KEY") or ""
        _doc_path = f"{dr_institute_id}/dr-proof-doc.txt"
        _doc_payload = b"EduSHAMIIT Complete Migration Document Proof v2.1"
        _disk_rel = f"documents/dr_proof_{dr_institute_id}.txt"
        _disk_abs = f"/app/assets/{_disk_rel}"
        os.makedirs(os.path.dirname(_disk_abs), exist_ok=True)
        with open(_disk_abs, "wb") as _df:
            _df.write(_doc_payload)
        exec_sql_sync(
            "UPDATE public.notices SET links = %s::jsonb WHERE id = %s::uuid;",
            (json.dumps([_disk_rel]), notice_id),
            fetch=False,
        )
        if _sk:
            with _hx.Client(timeout=10.0) as _hc:
                _up_r = _hc.post(
                    f"{_sb_url}/storage/v1/object/documents/{_doc_path}",
                    headers={"Authorization": f"Bearer {_sk}", "apikey": _sk, "Content-Type": "text/plain", "x-upsert": "true"},
                    content=_doc_payload,
                )
                assert _up_r.status_code in (200, 201), f"Storage seed upload failed: {_up_r.status_code} {_up_r.text}"

        client = TestClient(app)

        # ------------------------------------------------------------------
        # A. INTEGRATIONS HUB + HMAC WEBHOOK STUDIO
        # ------------------------------------------------------------------
        r_int = client.get(f"/api/admin/system-config/integrations/overview?institute_id={dr_institute_id}")
        assert r_int.status_code == 200, f"Integrations overview failed: {r_int.text}"
        connectors = r_int.json()["data"]["connectors"]
        assert len(connectors) >= 9, f"Expected >= 9 catalog connectors, got {len(connectors)}"

        # Configure S3 storage connector & Zoom connector
        r_save_c = client.put(
            "/api/admin/system-config/integrations/connectors/s3_cloud_storage",
            json={
                "institute_id": dr_institute_id,
                "is_enabled": True,
                "config_json": {"bucket_name": "live-classes", "region": "us-east-1"},
                "secrets": {"access_key": "test-ak", "secret_key": "super-secret-value-1234"},
            },
        )
        assert r_save_c.status_code == 200, f"Connector save failed: {r_save_c.text}"

        # Verify secret masking on GET
        r_int2 = client.get(f"/api/admin/system-config/integrations/overview?institute_id={dr_institute_id}")
        s3_item = next(c for c in r_int2.json()["data"]["connectors"] if c["connector_code"] == "s3_cloud_storage")
        assert s3_item["has_secrets"]["secret_key"] is True
        assert "super-secret-value-1234" not in json.dumps(s3_item), "Raw secret leaked in overview!"

        # Test connector health probe
        r_test_c = client.post(f"/api/admin/system-config/integrations/connectors/s3_cloud_storage/test?institute_id={dr_institute_id}")
        assert r_test_c.status_code == 200, f"Connector test unexpected status: {r_test_c.text}"
        assert "latency_ms" in r_test_c.json()["data"]

        # Create Webhook, verify signing secret, test delivery, rotate secret, replay
        r_wh = client.post(
            "/api/admin/system-config/webhooks",
            json={
                "institute_id": dr_institute_id,
                "name": "DR Echo Receiver",
                "endpoint_url": "https://example.org/webhook-dr-sink",
                "subscribed_events": ["student.enrolled", "backup.completed"],
                "is_active": True,
            },
        )
        assert r_wh.status_code == 200, f"Webhook create failed: {r_wh.text}"
        wh_data = r_wh.json()["data"]
        webhook_id = wh_data["id"]
        orig_secret = wh_data["signing_secret_once"]
        assert orig_secret.startswith("whsec_")

        # Rotate secret -> zero-downtime v0/v1 dual window
        r_rot = client.post(f"/api/admin/system-config/webhooks/{webhook_id}/rotate-secret?institute_id={dr_institute_id}")
        assert r_rot.status_code == 200, f"Rotate failed: {r_rot.text}"
        new_secret = r_rot.json()["data"]["new_secret"]
        assert new_secret != orig_secret and new_secret.startswith("whsec_")

        # Point webhook to internal TestClient? No, test signature generation logic directly + update URL & ping!
        # Also test /webhooks/echo-receiver directly with HMAC headers
        r_echo = client.post(
            "/api/admin/system-config/webhooks/echo-receiver",
            json={"test": True},
            headers={"X-EduSHAMIIT-Event": "webhook.test", "X-EduSHAMIIT-Signature-256": "t=123,v1=abc"},
        )
        assert r_echo.status_code == 200 and r_echo.json()["signature_header_present"] is True

        # Dispatch webhook test (logs delivery + records HMAC signature header)
        r_wh_test = client.post(
            f"/api/admin/system-config/webhooks/{webhook_id}/test?institute_id={dr_institute_id}",
            json={"event_type": "backup.completed", "payload_override": {"marker": "dr-check"}},
        )
        assert r_wh_test.status_code == 200
        sig_hdr = r_wh_test.json()["data"]["signature_header"]
        assert "v1=" in sig_hdr and "v0=" in sig_hdr, f"Dual-secret signature missing v0/v1: {sig_hdr}"

        # Replay recorded delivery
        delivs = client.get(f"/api/admin/system-config/integrations/overview?institute_id={dr_institute_id}").json()["data"]["deliveries"]
        assert len(delivs) >= 1, "Delivery log missing"
        r_replay = client.post(f"/api/admin/system-config/webhooks/deliveries/{delivs[0]['id']}/replay?institute_id={dr_institute_id}")
        assert r_replay.status_code == 200

        print("[PASS] Integrations Catalog, Secret Masking & HMAC Webhooks verified.")

        # ------------------------------------------------------------------
        # B. BACKUP + STRICT TENANT ISOLATION + DISASTER RECOVERY RESTORE
        # ------------------------------------------------------------------
        # Create unencrypted .edubkp.json.gz full_bundle snapshot (DB + Reference Catalogs + Documents/Storage)
        r_bkp = client.post(
            "/api/admin/system-config/backups/create",
            json={
                "institute_id": dr_institute_id,
                "scope": "full",
                "content_mode": "full_bundle",
                "destination_mode": "server",
                "encrypt": False,
                "notes": "DR full baseline snapshot",
            },
        )
        assert r_bkp.status_code == 200, f"Backup create failed: {r_bkp.text}"
        bkp_meta = r_bkp.json()["data"]
        bkp_id = bkp_meta["id"]
        backup_ids_created.append(bkp_id)
        assert int(bkp_meta["total_rows"]) >= 6, f"Expected >=6 exported rows, got {bkp_meta}"
        mf_created = bkp_meta.get("manifest_json") or {}
        assert mf_created.get("includes_database") is True and mf_created.get("includes_documents") is True
        assert int(mf_created.get("storage_total_files") or 0) >= 2, f"Expected storage + disk files in bundle: {mf_created}"

        # Also test documents_only mode cleanly
        r_doc_only = client.post(
            "/api/admin/system-config/backups/create",
            json={
                "institute_id": dr_institute_id,
                "content_mode": "documents_only",
                "destination_mode": "server",
                "encrypt": False,
                "notes": "DR documents only snapshot",
            },
        )
        assert r_doc_only.status_code == 200, f"Documents-only backup failed: {r_doc_only.text}"
        backup_ids_created.append(r_doc_only.json()["data"]["id"])
        assert int((r_doc_only.json()["data"].get("manifest_json") or {}).get("storage_total_files") or 0) >= 2

        # Verify checksum via API
        r_ver = client.post(f"/api/admin/system-config/backups/{bkp_id}/verify?institute_id={dr_institute_id}", json={})
        assert r_ver.status_code == 200 and r_ver.json()["data"]["verified"] is True

        # Download raw .edubkp.json.gz bytes (simulating local PC download)
        r_dl = client.get(f"/api/admin/system-config/backups/{bkp_id}/download?institute_id={dr_institute_id}")
        assert r_dl.status_code == 200, f"Download failed: {r_dl.status_code}"
        archive_bytes = r_dl.content
        assert hashlib.sha256(archive_bytes).hexdigest() == bkp_meta["checksum_sha256"]

        # Verify strict institute isolation inside downloaded archive!
        raw_doc = json.loads(gzip.decompress(archive_bytes).decode("utf-8"))
        exported_institutes = [s["id"] for s in raw_doc["tables"].get("public.institutes", [])]
        assert exported_institutes == [dr_institute_id], f"Institutes leaked into archive: {exported_institutes}"
        if other_institute_id and other_institute_id != dr_institute_id:
            archive_text = json.dumps(raw_doc["tables"])
            assert other_institute_id not in archive_text, "SECURITY VIOLATION: Another institute's UUID leaked into archive!"

        # Also test encrypted .edubkp.enc backup & schedule save
        r_bkp_enc = client.post(
            "/api/admin/system-config/backups/create",
            json={
                "institute_id": dr_institute_id,
                "scope": "full",
                "destination_mode": "server",
                "encrypt": True,
                "passphrase": "StrongDRPassphrase!2026",
                "notes": "DR encrypted snapshot",
            },
        )
        assert r_bkp_enc.status_code == 200, f"Encrypted backup failed: {r_bkp_enc.text}"
        enc_id = r_bkp_enc.json()["data"]["id"]
        backup_ids_created.append(enc_id)
        enc_bytes = client.get(f"/api/admin/system-config/backups/{enc_id}/download?institute_id={dr_institute_id}").content
        assert enc_bytes.startswith(b"EDUBKP2ENC:"), "Encrypted magic header missing!"

        r_sched = client.put(
            "/api/admin/system-config/backups/schedule",
            json={
                "institute_id": dr_institute_id,
                "is_enabled": True,
                "frequency": "daily",
                "run_hour_utc": 3,
                "run_minute_utc": 15,
                "retention_count": 7,
                "retention_days": 30,
                "destination_mode": "server",
                "encrypt_backups": True,
            },
        )
        assert r_sched.status_code == 200 and r_sched.json()["data"]["is_enabled"] is True

        # SIMULATE TOTAL CATASTROPHIC WIPE / CRASH ON THIS INSTITUTE (DB + Storage + Disk)!
        exec_sql_sync("DELETE FROM public.xp_goals WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.broadcast_analytics_snapshots WHERE broadcast_id = %s;", (lb_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.live_broadcasts WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.notices WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.academic_classes WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.system_configurations WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.institute_integration_connectors WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        exec_sql_sync("UPDATE public.institutes SET name = 'CORRUPTED NAME' WHERE id = %s::uuid;", (dr_institute_id,), fetch=False)
        if os.path.isfile(_disk_abs):
            os.remove(_disk_abs)
        if _sk:
            with _hx.Client(timeout=10.0) as _hc:
                _hc.delete(f"{_sb_url}/storage/v1/object/documents/{_doc_path}", headers={"Authorization": f"Bearer {_sk}", "apikey": _sk})

        assert len(exec_sql_sync("SELECT id FROM public.notices WHERE institute_id = %s::uuid;", (dr_institute_id,))) == 0
        assert len(exec_sql_sync("SELECT id FROM public.academic_classes WHERE institute_id = %s::uuid;", (dr_institute_id,))) == 0
        assert len(exec_sql_sync("SELECT id FROM public.xp_goals WHERE institute_id = %s::uuid;", (dr_institute_id,))) == 0
        assert not os.path.isfile(_disk_abs)

        # Preflight Inspect uploaded .edubkp.enc (requires passphrase first, then succeeds with passphrase)
        r_insp_locked = client.post(
            "/api/admin/system-config/backups/inspect",
            data={"institute_id": dr_institute_id},
            files={"file": ("dr_backup.edubkp.enc", enc_bytes, "application/octet-stream")},
        )
        assert r_insp_locked.status_code == 200 and r_insp_locked.json()["data"]["requires_passphrase"] is True

        r_insp_ok = client.post(
            "/api/admin/system-config/backups/inspect",
            data={"institute_id": dr_institute_id, "passphrase": "StrongDRPassphrase!2026"},
            files={"file": ("dr_backup.edubkp.enc", enc_bytes, "application/octet-stream")},
        )
        assert r_insp_ok.status_code == 200 and r_insp_ok.json()["data"]["checksum_valid"] is True

        # RESTORE FROM UPLOADED ENCRYPTED ARCHIVE (Cross-server / crash recovery path!)
        r_rest = client.post(
            "/api/admin/system-config/backups/restore-upload",
            data={
                "institute_id": dr_institute_id,
                "restore_mode": "replace_institute",
                "passphrase": "StrongDRPassphrase!2026",
                "create_safety_snapshot": "false",
            },
            files={"file": ("dr_backup.edubkp.enc", enc_bytes, "application/octet-stream")},
        )
        assert r_rest.status_code == 200, f"Disaster recovery restore failed: {r_rest.text}"
        rest_data = r_rest.json()["data"]
        assert rest_data["checksum_verified"] is True
        assert int(rest_data["total_rows_restored"]) >= 6
        # Verify BOTH DB edge-cases AND Storage + Disk files restored cleanly!
        rest_xp = exec_sql_sync("SELECT title, bonus_conditions::text AS bc FROM public.xp_goals WHERE institute_id = %s::uuid;", (dr_institute_id,))
        assert len(rest_xp) == 1 and rest_xp[0]["title"] == "DR Null Jsonb Goal" and rest_xp[0]["bc"] == "null", f"xp_goals restore mismatch: {rest_xp}"
        rest_bas = exec_sql_sync("SELECT viewer_count FROM public.broadcast_analytics_snapshots WHERE broadcast_id IN (SELECT id FROM public.live_broadcasts WHERE institute_id = %s::uuid);", (dr_institute_id,))
        assert len(rest_bas) == 1 and int(rest_bas[0]["viewer_count"]) == 42, f"broadcast_analytics restore mismatch: {rest_bas}"
        assert os.path.isfile(_disk_abs) and open(_disk_abs, "rb").read() == _doc_payload, "Disk asset file not restored byte-for-byte!"
        if _sk:
            with _hx.Client(timeout=10.0) as _hc:
                _dl_st = _hc.get(f"{_sb_url}/storage/v1/object/documents/{_doc_path}", headers={"Authorization": f"Bearer {_sk}", "apikey": _sk})
                assert _dl_st.status_code == 200 and _dl_st.content == _doc_payload, f"Supabase Storage doc not restored: {_dl_st.status_code}"

        # VERIFY ALL DATA & CONFIGS RESTORED IDENTICALLY WITHOUT BREAKING ANYTHING!
        rest_institute = exec_sql_sync("SELECT name FROM public.institutes WHERE id = %s::uuid;", (dr_institute_id,))[0]
        assert rest_institute["name"] == "Disaster Recovery Test Institute", f"Institute name not restored: {rest_institute}"
        rest_notices = exec_sql_sync("SELECT title, content FROM public.notices WHERE institute_id = %s::uuid;", (dr_institute_id,))
        assert len(rest_notices) == 1 and rest_notices[0]["title"] == "DR Snapshot Marker Notice"
        rest_classes = exec_sql_sync("SELECT name FROM public.academic_classes WHERE institute_id = %s::uuid;", (dr_institute_id,))
        assert len(rest_classes) == 1 and rest_classes[0]["name"] == "DR Quantum Mechanics"
        rest_cfg = exec_sql_sync("SELECT system_name, advanced_settings FROM public.system_configurations WHERE institute_id = %s::uuid;", (dr_institute_id,))
        assert len(rest_cfg) == 1 and rest_cfg[0]["system_name"] == "DR Test ERP"
        assert rest_cfg[0]["advanced_settings"]["api_rate_limit_rpm"] == 555

        # Ensure other institutes were NOT affected
        if other_institute_id:
            other_chk = exec_sql_sync("SELECT id FROM public.institutes WHERE id = %s::uuid;", (other_institute_id,))
            assert len(other_chk) == 1

        print("[PASS] Backup, Institute Isolation, Encryption, Crash Wipe & Transactional Restore verified 100%.")

        # ------------------------------------------------------------------
        # C. ADVANCED TELEMETRY, CACHE FLUSH & INTEGRITY SCAN
        # ------------------------------------------------------------------
        r_tel = client.get(f"/api/admin/system-config/advanced/telemetry?institute_id={dr_institute_id}")
        assert r_tel.status_code == 200
        tel = r_tel.json()["data"]
        assert tel["database"]["online"] is True and tel["database"]["latency_ms"] is not None

        r_hc = client.post("/api/admin/system-config/maintenance/health-check")
        assert r_hc.status_code == 200 and r_hc.json()["data"]["database"] == "online"

        r_scan = client.post(f"/api/admin/system-config/advanced/integrity-scan?institute_id={dr_institute_id}")
        assert r_scan.status_code == 200
        scan_checks = r_scan.json()["data"]["checks"]
        assert len(scan_checks) >= 4
        assert all(c["status"] == "pass" for c in scan_checks), f"Integrity scan not 100% pass: {scan_checks}"
        ti_chk = next(c for c in scan_checks if "Cross-Tenant Orphan" in c["check"])
        assert "0 anomalies found" in ti_chk["detail"], f"Expected 0 anomalies: {ti_chk}"

        # Verify DB auto-inheritance trigger resolves institute_id automatically if omitted on insert
        ex_rows = exec_sql_sync("SELECT id::text FROM public.exams WHERE institute_id = %s::uuid LIMIT 1;", (other_institute_id or dr_institute_id,))
        if ex_rows:
            _sub_id = str(uuid.uuid4())
            try:
                exec_sql_sync(
                    "INSERT INTO public.exam_submissions (id, exam_id, student_id, status) VALUES (%s::uuid, %s::uuid, %s::uuid, 'submitted');",
                    (_sub_id, ex_rows[0]["id"], actor_uid),
                    fetch=False,
                )
                sub_chk = exec_sql_sync("SELECT institute_id::text FROM public.exam_submissions WHERE id = %s::uuid;", (_sub_id,))
                assert sub_chk and sub_chk[0]["institute_id"] == (other_institute_id or dr_institute_id)
            finally:
                exec_sql_sync("DELETE FROM public.exam_submissions WHERE id = %s::uuid;", (_sub_id,), fetch=False)

        # ------------------------------------------------------------------
        # D. MAINTENANCE MODE GATE & CROSS-INSTITUTE TENANT ISOLATION CHECKS
        # ------------------------------------------------------------------
        exec_sql_sync("UPDATE public.system_configurations SET maintenance_mode = TRUE WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        from app.main import invalidate_maintenance_cache
        invalidate_maintenance_cache()

        # Non-privileged request for this institute -> HTTP 503 Maintenance
        r_maint_block = client.get("/api/notices", headers={"X-Institute-Id": dr_institute_id})
        assert r_maint_block.status_code == 503, f"Expected 503 during maintenance mode, got {r_maint_block.status_code}"

        # Admin system-config endpoint remains reachable during maintenance mode!
        r_maint_cfg = client.get(f"/api/admin/system-config?institute_id={dr_institute_id}", headers={"X-Institute-Id": dr_institute_id})
        assert r_maint_cfg.status_code == 200

        exec_sql_sync("UPDATE public.system_configurations SET maintenance_mode = FALSE WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
        invalidate_maintenance_cache()

        # Non-platform institute admin trying to inspect/restore another institute's archive -> blocked cleanly!
        if other_institute_id and other_institute_id != dr_institute_id:
            non_plat_state = {"flag": False}
            def non_platform_user_factory():
                u = _make_super_admin(other_institute_id, actor_uid)
                u["is_platform_admin"] = False
                u["is_system_root"] = False
                u["role"] = "admin"
                return u
            for dep_fn in list(seen_deps):
                app.dependency_overrides[dep_fn] = non_platform_user_factory
            r_xtenant = client.post(
                "/api/admin/system-config/backups/inspect",
                data={"institute_id": other_institute_id},
                files={"file": ("dr_backup.edubkp.json.gz", archive_bytes, "application/gzip")},
            )
            assert r_xtenant.status_code == 403, f"Cross-tenant inspect should return 403, got {r_xtenant.status_code} {r_xtenant.text}"

        print("[PASS] Advanced Telemetry, Maintenance Gate (503) & Cross-Institute Tenant Isolation verified.")
        print("DR_ENTERPRISE_TEST_SUCCESS")
    finally:
        app.dependency_overrides.clear()
        app.dependency_overrides.update(orig_overrides)
        _auth_mod.get_current_user_optional = orig_opt
        # Cleanup test artifacts & test institute
        try:
            for bid in backup_ids_created:
                rows = exec_sql_sync("SELECT file_path FROM public.institute_backup_archives WHERE id = %s::uuid;", (bid,))
                if rows and rows[0].get("file_path") and os.path.isfile(rows[0]["file_path"]):
                    os.remove(rows[0]["file_path"])
            import shutil
            shutil.rmtree(f"/app/assets/backups/{dr_institute_id}", ignore_errors=True)
            if os.path.isfile(_disk_abs):
                os.remove(_disk_abs)
            if _sk:
                with _hx.Client(timeout=10.0) as _hc:
                    _hc.delete(f"{_sb_url}/storage/v1/object/documents/{_doc_path}", headers={"Authorization": f"Bearer {_sk}", "apikey": _sk})
            exec_sql_sync("DELETE FROM public.xp_goals WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.broadcast_analytics_snapshots WHERE broadcast_id IN (SELECT id FROM public.live_broadcasts WHERE institute_id = %s::uuid);", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.live_broadcasts WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.audit_logs WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.institute_backup_archives WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.institute_backup_schedules WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.institute_webhook_deliveries WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.institute_webhook_endpoints WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.institute_integration_connectors WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.notices WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.academic_classes WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.system_configurations WHERE institute_id = %s::uuid;", (dr_institute_id,), fetch=False)
            exec_sql_sync("DELETE FROM public.institutes WHERE id = %s::uuid;", (dr_institute_id,), fetch=False)
        except Exception as cleanup_e:
            print(f"[WARN] Cleanup warning: {cleanup_e}", file=sys.stderr)


if __name__ == "__main__":
    run_suite()
