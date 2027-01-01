"""
EduSHAMIIT E2E Verification: Event-Driven Notification Push (pg_notify + tracked dedupe),
Live-Chat Non-Profile Actor FK Fix, Work Compat SPs & Documents Snapshot Exclusion
====================================================================================
"""
from __future__ import annotations

import json
import os
import select
import uuid
from datetime import datetime, timedelta, timezone

import psycopg2
from fastapi.testclient import TestClient

os.environ["TESTING"] = "1"
from app.config import settings  # noqa: E402
from app.core.platform_security import invalidate_platform_identity_cache  # noqa: E402
from app.main import app  # noqa: E402
from app.platform.auth import _mint_platform_jwt  # noqa: E402
from app.services.db_pool import call_sp, exec_sql_sync  # noqa: E402


def _seed_partner_actor(label: str) -> dict:
    tag = uuid.uuid4().hex[:8]
    partner_id = str(uuid.uuid4())
    user_id = str(uuid.uuid4())
    email = f"perf_partner_{label}_{tag}@test.local"
    exec_sql_sync(
        """
        INSERT INTO public.federated_partners (id, partner_code, company_name, owner_email, status)
        VALUES (%s::uuid, %s, %s, %s, 'Active');
        """,
        (partner_id, f"PRF-{label.upper()}-{tag[:4]}", f"Perf Partner {label} {tag}", email),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
        VALUES (%s::uuid, '00000000-0000-0000-0000-000000000000'::uuid, 'authenticated', 'authenticated', %s, '', NOW(), NOW(), NOW())
        ON CONFLICT (id) DO NOTHING;
        """,
        (user_id, email),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner, all_institutes_scope, partner_id)
        VALUES (%s::uuid, %s, %s, 'active', TRUE, FALSE, %s::uuid);
        """,
        (user_id, email, f"Partner {label}", partner_id),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
        VALUES (%s::uuid, %s::uuid, %s, NOW());
        """,
        (user_id, partner_id, email),
        fetch=False,
    )
    role_rows = exec_sql_sync("SELECT id::text FROM public.platform_roles WHERE code = 'PLATFORM_OWNER' LIMIT 1;")
    if role_rows:
        exec_sql_sync(
            "INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active) VALUES (%s::uuid, %s::uuid, TRUE) ON CONFLICT DO NOTHING;",
            (user_id, role_rows[0]["id"]),
            fetch=False,
        )
    jti = str(uuid.uuid4())
    exp = datetime.now(timezone.utc) + timedelta(hours=1)
    exec_sql_sync(
        """
        INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, ip_address, device_name, browser_name, expires_at)
        VALUES (%s::uuid, %s, '127.0.0.1', 'Pytest', 'TestClient', %s);
        """,
        (user_id, jti, exp),
        fetch=False,
    )
    tok, _ = _mint_platform_jwt(
        user_id,
        email,
        jti,
        [{"is_system_owner": True}],
        mfa_pending=False,
        partner_id=partner_id,
    )
    return {
        "partner_id": partner_id,
        "user_id": user_id,
        "email": email,
        "headers": {"Authorization": f"Bearer {tok}"},
    }


def _cleanup_partner_actor(actor: dict | None) -> None:
    if not actor:
        return
    pid = actor["partner_id"]
    uid = actor["user_id"]
    exec_sql_sync("DELETE FROM public.notifications WHERE user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_work_items WHERE partner_id = %s::uuid;", (pid,), fetch=False)
    exec_sql_sync("DELETE FROM public.document_versions WHERE document_id IN (SELECT id FROM public.user_documents WHERE owner_id = %s::uuid);", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.user_documents WHERE owner_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (uid,), fetch=False)
    exec_sql_sync("DELETE FROM public.federated_partners WHERE id = %s::uuid;", (pid,), fetch=False)
    exec_sql_sync("DELETE FROM auth.users WHERE id = %s::uuid;", (uid,), fetch=False)


def test_edu_pg_notify_trigger_and_tracked_dedupe():
    tag = uuid.uuid4().hex[:8]
    dedupe_key = f"edu_e2e_evt_{tag}"
    actor = None

    listen_conn = psycopg2.connect(settings.DATABASE_URL)
    listen_conn.autocommit = True
    listen_cur = listen_conn.cursor()
    listen_cur.execute("LISTEN notification_created;")

    try:
        actor = _seed_partner_actor("evt")
        uid = actor["user_id"]
        pid = actor["partner_id"]

        rows1 = exec_sql_sync(
            """
            SELECT notification_id::text AS notification_id, was_created
            FROM public.fn_emit_notification_tracked(
                NULL::uuid, %s::uuid, 'Edu Event Alert', %s,
                'e2e_test', 'General', 'medium', NULL::uuid, 'e2e_ref', '/platform/work/board',
                'partner', NULL::uuid, NULL::text, %s::uuid, %s::jsonb, %s
            );
            """,
            (uid, f"Body {tag}", pid, json.dumps({"tag": tag}), dedupe_key),
        )
        assert rows1 and rows1[0]["was_created"] is True
        nid = rows1[0]["notification_id"]

        received_payload = None
        for _ in range(10):
            if select.select([listen_conn], [], [], 0.5) != ([], [], []):
                listen_conn.poll()
                while listen_conn.notifies:
                    note = listen_conn.notifies.pop(0)
                    parsed = json.loads(note.payload)
                    if parsed.get("id") == nid:
                        received_payload = parsed
                        break
            if received_payload:
                break
        assert received_payload is not None, "Expected Postgres pg_notify('notification_created') on insert"
        assert received_payload["user_id"] == uid
        assert received_payload["title"] == "Edu Event Alert"

        rows2 = exec_sql_sync(
            """
            SELECT notification_id::text AS notification_id, was_created
            FROM public.fn_emit_notification_tracked(
                NULL::uuid, %s::uuid, 'Edu Event Alert Updated', %s,
                'e2e_test', 'General', 'medium', NULL::uuid, 'e2e_ref', '/platform/work/board',
                'partner', NULL::uuid, NULL::text, %s::uuid, %s::jsonb, %s
            );
            """,
            (uid, f"Body 2 {tag}", pid, json.dumps({"tag": tag}), dedupe_key),
        )
        assert rows2 and rows2[0]["notification_id"] == nid
        assert rows2[0]["was_created"] is False

        extra_hit = False
        if select.select([listen_conn], [], [], 0.3) != ([], [], []):
            listen_conn.poll()
            for note in listen_conn.notifies:
                if json.loads(note.payload).get("id") == nid:
                    extra_hit = True
        assert extra_hit is False, "Deduped update must NOT emit second notification_created notify"
    finally:
        try:
            listen_cur.close()
            listen_conn.close()
        except Exception:
            pass
        _cleanup_partner_actor(actor)


def test_edu_livechat_fk_work_compat_and_docs_perf_e2e():
    tag = uuid.uuid4().hex[:8]
    actor = None
    created_doc_ids: list[str] = []

    with TestClient(app) as client:
        orig_cfg_rows = exec_sql_sync("SELECT id, institute_id, draft_config, updated_by FROM public.live_chat_configs LIMIT 1;")
        orig_draft = orig_cfg_rows[0]["draft_config"] if orig_cfg_rows else None
        orig_updated_by = orig_cfg_rows[0]["updated_by"] if orig_cfg_rows else None
        orig_inst_id = orig_cfg_rows[0]["institute_id"] if orig_cfg_rows else None

        try:
            actor = _seed_partner_actor("perf")
            hdrs = actor["headers"]
            uid = actor["user_id"]

            # 1. Live-Chat config draft SP handles non-profile UUID safely (no 500 FK crash)
            fake_actor = str(uuid.uuid4())
            if orig_inst_id:
                cfg_res = client.portal.call(
                    call_sp,
                    "fn_lc_admin_save_config_draft",
                    "%s::uuid, %s::uuid, %s::jsonb",
                    (str(orig_inst_id), fake_actor, json.dumps(orig_draft or {"widget_title": "Test"})),
                )
                assert cfg_res is not None

            # 2. Cached compat endpoints & Work Item detail SP
            for path in (
                "/api/platform/compat/v1-work/boards",
                "/api/platform/compat/v1-work/sprints",
                "/api/platform/compat/v1-work/teams",
                "/api/platform/compat/v1-work/users",
                "/api/platform/compat/v1-work/academic-options",
                "/api/platform/compat/users/blocked",
                "/api/platform/compat/v1-lookups/code/WORK_BOARD",
            ):
                resp = client.get(path, headers=hdrs)
                assert resp.status_code == 200, (path, resp.text)

            w_create = client.post(
                "/api/platform/compat/v1-work/items",
                headers=hdrs,
                json={"title": f"Edu Perf E2E Task {tag}", "work_type": "task", "priority": "medium"},
            )
            assert w_create.status_code in (200, 201), w_create.text
            w_body = w_create.json()
            w_id = str((w_body.get("data") or w_body.get("item") or w_body)["id"])

            w_get = client.get(f"/api/platform/compat/v1-work/items/{w_id}", headers=hdrs)
            assert w_get.status_code == 200, w_get.text
            w_get_body = w_get.json()
            assert (w_get_body.get("data") or w_get_body.get("item") or w_get_body)["id"] == w_id

            # 3. Documents GET omits heavy content_snapshot blobs from versions array
            prof_rows = exec_sql_sync(
                """
                SELECT id::text AS uid, institute_id::text AS inst_id, email, role
                FROM public.profiles
                WHERE institute_id IS NOT NULL
                LIMIT 1;
                """
            )
            created_doc_id = None
            if prof_rows:
                from jose import jwt as _jose_jwt
                pr = prof_rows[0]
                now_utc = datetime.now(timezone.utc)
                inst_tok = _jose_jwt.encode(
                    {
                        "sub": pr["uid"],
                        "email": pr["email"],
                        "role": pr["role"] or "super_admin",
                        "user_metadata": {"institute_id": pr["inst_id"], "role": pr["role"] or "super_admin"},
                        "app_metadata": {"institute_id": pr["inst_id"], "role": pr["role"] or "super_admin"},
                        "aud": "authenticated",
                        "iat": int(now_utc.timestamp()),
                        "exp": int((now_utc + timedelta(hours=1)).timestamp()),
                    },
                    settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET,
                    algorithm="HS256",
                )
                inst_hdrs = {"Authorization": f"Bearer {inst_tok}"}
                d_create = client.post(
                    "/api/documents/save-ai",
                    headers=inst_hdrs,
                    json={"title": f"Edu Perf Doc {tag}", "content": "Initial payload", "description": "Perf"},
                )
                assert d_create.status_code in (200, 201), d_create.text
                created_doc_id = str(d_create.json()["data"]["document"]["id"])
                created_doc_ids.append(created_doc_id)
                exec_sql_sync(
                    """
                    INSERT INTO public.document_versions (
                        id, document_id, version_number, file_url, file_name, file_size,
                        change_summary, content_snapshot, created_at
                    ) VALUES (
                        gen_random_uuid(), %s::uuid, 2, %s, %s, 512,
                        'v2-edu', %s::jsonb, NOW()
                    );
                    """,
                    (created_doc_id, f"/api/documents/{created_doc_id}/download?v=2", f"edu_perf_{tag}.docx", json.dumps({"html": "<p>Heavy</p>" * 100})),
                    fetch=False,
                )
                d_get = client.get(f"/api/documents/{created_doc_id}", headers=inst_hdrs)
                assert d_get.status_code == 200, d_get.text
                dg_body = d_get.json()
                doc_obj = (dg_body.get("data") or {}).get("document") or dg_body.get("document") or dg_body.get("data") or dg_body
                versions = doc_obj.get("versions") or []
                assert len(versions) >= 1, "Expected saved version metadata in document GET response"
                for v in versions:
                    assert "content_snapshot" not in v, "Heavy content_snapshot must not be serialized in document GET versions list"
                    assert v.get("has_snapshot") is True

            client.portal.call(invalidate_platform_identity_cache, uid)
            me = client.get("/api/platform/auth/me", headers=hdrs)
            assert me.status_code == 200, me.text
        finally:
            if orig_cfg_rows:
                exec_sql_sync(
                    "UPDATE public.live_chat_configs SET draft_config = %s::jsonb, updated_by = %s WHERE id = %s;",
                    (json.dumps(orig_draft), orig_updated_by, orig_cfg_rows[0]["id"]),
                    fetch=False,
                )
            if created_doc_ids:
                exec_sql_sync("DELETE FROM public.document_versions WHERE document_id = ANY(%s::uuid[]);", (created_doc_ids,), fetch=False)
                exec_sql_sync("DELETE FROM public.user_documents WHERE id = ANY(%s::uuid[]);", (created_doc_ids,), fetch=False)
            _cleanup_partner_actor(actor)
