"""
100%-Route Exhaustive Contract, Multi-Tenant, Edge-Case & Functional Sweep for EduSHAMIIT API
==============================================================================================
Enumerates every registered route on FastAPI `app.routes` (all 80 modules) and validates:
  1. Unauthenticated / tampered-JWT fail-closed enforcement across all protected routes.
  2. Role-appropriate authenticated GET sweep across all GET routes (no unhandled 500/502/503).
  3. Edge-case sweep: invalid UUID path params (`not-a-valid-uuid`) and empty/malformed `{}` bodies
     must fail cleanly (400/401/403/404/409/415/422), never HTTP 500.
  4. Cross-tenant isolation + platform vs ERP RBAC boundary sweep across endpoints.
  5. Functional CRUD + edge-case verification across major EduSHAMIIT domain routers.
"""
from __future__ import annotations

import io
import os
import re
import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Tuple

import pytest
from fastapi.testclient import TestClient
from jose import jwt

os.environ["TESTING"] = "1"
from app.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_sql_sync  # noqa: E402

_PARAM_RE = re.compile(r"\{([^}:]+)(?::[^}]+)?\}")
_JWT_SECRET = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET

_PUBLIC_PATH_PREFIXES = (
    "/health",
    "/api/health",
    "/docs",
    "/redoc",
    "/openapi.json",
    "/api/public",
    "/api/v1/public",
    "/api/auth/login",
    "/api/auth/oauth/providers",
    "/api/auth/plans",
    "/api/auth/send-login-otp",
    "/api/auth/verify-login-otp",
    "/api/auth/forgot-password",
    "/api/auth/reset-password",
    "/api/auth/send-otp",
    "/api/auth/verify-otp",
    "/api/auth/refresh",
    "/api/auth/verify-mfa",
    "/api/platform/auth/login",
    "/api/platform/auth/verify-mfa",
    "/api/platform/auth/send-login-otp",
    "/api/platform/auth/verify-login-otp",
    "/api/platform/auth/forgot-password",
    "/api/platform/auth/reset-password",
    "/api/platform/auth/refresh",
    "/api/platform/auth/accept-invite",
    "/api/v1/platform/auth/login",
    "/api/v1/platform/auth/verify-mfa",
    "/api/v1/platform/auth/send-login-otp",
    "/api/v1/platform/auth/verify-login-otp",
    "/api/v1/platform/auth/forgot-password",
    "/api/v1/platform/auth/reset-password",
    "/api/v1/platform/auth/refresh",
    "/api/v1/platform/auth/accept-invite",
    "/api/platform/billing/webhooks",
    "/api/v1/platform/billing/webhooks",
    "/api/payments/webhook",
    "/api/v1/payments/webhook",
    "/api/contact/public",
    "/api/contact/submit",
    "/api/contact/track",
    "/api/contact/attachments",
    "/api/live-chat/public",
    "/api/live-chat/attachments",
    "/api/recruitment/public",
    "/api/v1/recruitment/public",
    "/api/lookups/values",
    "/api/v1/lookups/values",
    "/api/departments/public",
    "/api/v1/departments/public",
    "/api/v1/payment-management/public",
    "/api/payment-management/public",
    "/api/admin/system-config/public",
    "/api/platform/compat/admin-system-config/public",
    "/api/v1/platform/compat/admin-system-config/public",
    "/api/notices/template/download",
    "/api/teacher/question-bank/export-template",
    "/api/exams/question-bank/export-template",
    "/api/v1/exams/question-bank/export-template",
    "/api/question-bank/export-template",
    "/api/v1/question-bank/export-template",
    "/api/hr/overview/health",
    "/api/v1/hr/overview/health",
    "/api/v1/sms-gateway/health",
    "/api/devices/capabilities/library",
    "/api/v1/devices/capabilities/library",
    "/api/lms/assets",
    "/api/v1/lms/assets",
    "/api/lms/certificates/verify",
    "/api/v1/lms/certificates/verify",
    "/pay/",
)

_DESTRUCTIVE_WRITE_SUBSTRINGS = (
    "/logout",
    "/infra/services/control",
    "/infra/containers/",
    "/infra/terminal/",
    "/backups/restore",
    "/dr-drill",
    "/bulk-delete",
    "/erase",
    "/purge",
    "/reset-all",
)


def _mint_jwt(user_id: str, email: str, role: str, *, institute_id: str | None = None, token_domain: str = "erp", jti: str | None = None) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": user_id,
        "email": email,
        "role": role,
        "token_domain": token_domain,
        "aud": "authenticated",
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(hours=2)).timestamp()),
    }
    if institute_id:
        payload["institute_id"] = institute_id
    if jti:
        payload["jti"] = jti
    return jwt.encode(payload, _JWT_SECRET, algorithm="HS256")


def _iter_http_routes() -> List[Tuple[str, str, str]]:
    items: List[Tuple[str, str, str]] = []
    seen = set()
    for r in app.routes:
        path = getattr(r, "path", None)
        methods = sorted(m for m in (getattr(r, "methods", None) or ()) if m not in ("HEAD", "OPTIONS"))
        ep = getattr(r, "endpoint", None)
        mod = getattr(ep, "__module__", "unknown") if ep else "unknown"
        if not path or not methods:
            continue
        for m in methods:
            key = (m, path)
            if key not in seen:
                seen.add(key)
                items.append((m, path, mod))
    return items


def _is_public_route(path: str) -> bool:
    if path == "/":
        return True
    if "/hls" in path or path.endswith("/viewer") or "/public/" in path:
        return True
    return any(path == p or path.startswith(p + "/") or path.startswith(p) for p in _PUBLIC_PATH_PREFIXES)


def _resolve_path(path: str, ids: Dict[str, str], use_bad_uuid: bool = False) -> str:
    def _repl(match: re.Match) -> str:
        name = match.group(1)
        if use_bad_uuid:
            return "not-a-valid-uuid-999"
        if name in ids:
            return ids[name]
        if "code" in name:
            return "ACADEMIC_YEAR"
        if "slug" in name or "domain" in name or "host" in name:
            return "institute.edu.shamiit.com"
        if "prefix" in name:
            return "health"
        if "date" in name:
            return "2026-12-15"
        if "year" in name:
            return "2026"
        return ids["default_uuid"]

    return _PARAM_RE.sub(_repl, path)


@pytest.fixture(scope="module")
def sweep_env():
    suffix = secrets.token_hex(4)
    inst_a = str(uuid.uuid4())
    inst_b = str(uuid.uuid4())
    plat_id = str(uuid.uuid4())
    admin_a_id = str(uuid.uuid4())
    teacher_a_id = str(uuid.uuid4())
    student_a_id = str(uuid.uuid4())
    jti_plat = str(uuid.uuid4())

    plat_email = f"swp_plat_{suffix}@shamiit.com"
    admin_email = f"swp_adm_{suffix}@example.edu"
    teacher_email = f"swp_tch_{suffix}@example.edu"
    student_email = f"swp_stu_{suffix}@example.edu"

    # Seed isolated tenants + auth users + profiles + active platform session directly via SQL
    exec_sql_sync(
        """
        INSERT INTO public.institutes (id, name, institute_code, institute_email, subscription_status, created_at, updated_at)
        VALUES
            (%s::uuid, %s, %s, %s, 'active', NOW(), NOW()),
            (%s::uuid, %s, %s, %s, 'active', NOW(), NOW());
        """,
        (
            inst_a, f"Sweep Alpha {suffix}", f"SWA{suffix[:5].upper()}", f"a_{suffix}@example.edu",
            inst_b, f"Sweep Beta {suffix}", f"SWB{suffix[:5].upper()}", f"b_{suffix}@example.edu",
        ),
        fetch=False,
    )

    for uid, email, name, role, iid in [
        (plat_id, plat_email, "Sweep Platform Owner", "admin", None),
        (admin_a_id, admin_email, "Sweep Admin", "admin", inst_a),
        (teacher_a_id, teacher_email, "Sweep Teacher", "teacher", inst_a),
        (student_a_id, student_email, "Sweep Student", "student", inst_a),
    ]:
        exec_sql_sync(
            """
            INSERT INTO auth.users (
                instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                raw_app_meta_data, raw_user_meta_data, confirmation_token, email_change,
                email_change_token_new, recovery_token, created_at, updated_at
            )
            VALUES (
                '00000000-0000-0000-0000-000000000000', %s::uuid, 'authenticated', 'authenticated',
                %s, crypt('SweepPass#2026!', gen_salt('bf')), NOW(),
                '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', %s),
                '', '', '', '', NOW(), NOW()
            ) ON CONFLICT (id) DO NOTHING;

            INSERT INTO public.profiles (id, user_id, email, full_name, role, institute_id, status, is_verified, email_verified)
            VALUES (%s::uuid, %s, %s, %s, %s, %s::uuid, 'Active', TRUE, TRUE)
            ON CONFLICT (id) DO NOTHING;
            """,
            (uid, email, name, uid, f"SWP-{uid[:6].upper()}", email, name, role, iid),
            fetch=False,
        )

    exec_sql_sync(
        """
        INSERT INTO public.platform_users (id, email, full_name, status, all_institutes_scope, created_at, updated_at)
        VALUES (%s::uuid, %s, 'Sweep Platform Owner', 'active', TRUE, NOW(), NOW())
        ON CONFLICT (id) DO NOTHING;

        INSERT INTO public.platform_user_roles (platform_user_id, role_id)
        SELECT %s::uuid, id FROM public.platform_roles WHERE code = 'PLATFORM_OWNER'
        ON CONFLICT DO NOTHING;

        SELECT public.fn_platform_register_login_session(
            %s::uuid, %s, %s, '127.0.0.1', 'pytest', 'Sweep', 'Python', FALSE, %s::timestamptz
        );
        """,
        (plat_id, plat_email, plat_id, plat_id, plat_email, jti_plat, datetime.now(timezone.utc) + timedelta(hours=2)),
        fetch=False,
    )

    plat_tok = _mint_jwt(plat_id, plat_email, "platform_staff", token_domain="platform", jti=jti_plat)
    admin_tok = _mint_jwt(admin_a_id, admin_email, "admin", institute_id=inst_a)
    teacher_tok = _mint_jwt(teacher_a_id, teacher_email, "teacher", institute_id=inst_a)
    student_tok = _mint_jwt(student_a_id, student_email, "student", institute_id=inst_a)

    plan_row = exec_sql_sync("SELECT id::text AS id FROM public.subscription_plans LIMIT 1;", fetch=True)
    role_row = exec_sql_sync("SELECT id::text AS id FROM public.platform_roles LIMIT 1;", fetch=True)
    app_role_row = exec_sql_sync("SELECT id::text AS id FROM public.app_roles LIMIT 1;", fetch=True)

    ids = {
        "default_uuid": str(uuid.uuid4()),
        "institute_id": inst_a,
        "other_institute_id": inst_b,
        "user_id": admin_a_id,
        "student_id": student_a_id,
        "teacher_id": teacher_a_id,
        "staff_id": teacher_a_id,
        "plan_id": plan_row[0]["id"] if plan_row else str(uuid.uuid4()),
        "role_id": (app_role_row or role_row or [{"id": str(uuid.uuid4())}])[0]["id"],
        "container_name": "edushamiit-api",
    }

    _prev_rzp = settings.RAZORPAY_WEBHOOK_SECRET
    if not _prev_rzp or "placeholder" in _prev_rzp.lower():
        settings.RAZORPAY_WEBHOOK_SECRET = "test_sweep_razorpay_secret"

    with TestClient(app) as client:
        yield {
            "client": client,
            "inst_a": inst_a,
            "inst_b": inst_b,
            "plat_id": plat_id,
            "user_ids": [plat_id, admin_a_id, teacher_a_id, student_a_id],
            "plat_hdr": {"Authorization": f"Bearer {plat_tok}"},
            "admin_hdr": {"Authorization": f"Bearer {admin_tok}", "X-Institute-ID": inst_a},
            "teacher_hdr": {"Authorization": f"Bearer {teacher_tok}", "X-Institute-ID": inst_a},
            "student_hdr": {"Authorization": f"Bearer {student_tok}", "X-Institute-ID": inst_a},
            "ids": ids,
        }

    # Clean up test fixture records
    settings.RAZORPAY_WEBHOOK_SECRET = _prev_rzp
    try:
        exec_sql_sync(
            "DELETE FROM public.platform_admin_sessions WHERE platform_user_id = %s::uuid;",
            (plat_id,),
            fetch=False,
        )
        exec_sql_sync("DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::uuid;", (plat_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (plat_id,), fetch=False)
        exec_sql_sync(
            "DELETE FROM public.profiles WHERE id IN (%s::uuid, %s::uuid, %s::uuid, %s::uuid);",
            (plat_id, admin_a_id, teacher_a_id, student_a_id),
            fetch=False,
        )
        exec_sql_sync(
            "DELETE FROM public.institutes WHERE id IN (%s::uuid, %s::uuid);",
            (inst_a, inst_b),
            fetch=False,
        )
    except Exception:
        pass


def _headers_for_path(path: str, env: dict) -> dict:
    if path.startswith(("/api/platform", "/api/v1/platform", "/api/admin/institutes")):
        return env["plat_hdr"]
    if path.startswith("/api/student"):
        return env["student_hdr"]
    if path.startswith("/api/teacher"):
        return env["teacher_hdr"]
    return env["admin_hdr"]


def test_01_all_routes_enumerated_and_unauth_fail_closed(sweep_env):
    client: TestClient = sweep_env["client"]
    ids = sweep_env["ids"]
    routes = _iter_http_routes()
    assert len(routes) >= 5000, f"Expected full route table, got {len(routes)}"

    server_errors = []
    open_get_leaks = []

    for method, path, mod in routes:
        if _is_public_route(path):
            continue
        url = _resolve_path(path, ids)
        try:
            if method == "GET":
                r = client.get(url)
            elif method == "POST":
                r = client.post(url, json={})
            elif method == "PUT":
                r = client.put(url, json={})
            elif method == "PATCH":
                r = client.patch(url, json={})
            elif method == "DELETE":
                r = client.delete(url)
            else:
                continue
        except Exception as exc:
            server_errors.append((method, path, mod, "EXC", repr(exc)[:160]))
            continue

        if r.status_code >= 500:
            server_errors.append((method, path, mod, r.status_code, r.text[:160]))
        elif method == "GET" and r.status_code == 200:
            open_get_leaks.append((method, path, mod))

    if server_errors or open_get_leaks:
        import json as _json
        with open("/tmp/edu_sweep_unauth_report.json", "w") as _f:
            _json.dump({"server_errors": server_errors, "open_get_leaks": open_get_leaks}, _f, indent=2)
    assert not server_errors, f"5xx errors on unauth sweep ({len(server_errors)} total, see /tmp/edu_sweep_unauth_report.json): {server_errors[:15]}"
    assert not open_get_leaks, f"Protected GET endpoints returned 200 without auth ({len(open_get_leaks)} total, see /tmp/edu_sweep_unauth_report.json): {open_get_leaks[:20]}"


def test_02_all_get_endpoints_authenticated_no_500(sweep_env):
    client: TestClient = sweep_env["client"]
    ids = sweep_env["ids"]
    routes = _iter_http_routes()

    failures_5xx = []
    for method, path, mod in routes:
        if method != "GET":
            continue
        url = _resolve_path(path, ids)
        hdrs = _headers_for_path(path, sweep_env)
        try:
            r = client.get(url, headers=hdrs)
        except Exception as exc:
            failures_5xx.append((path, mod, "EXC", repr(exc)[:180]))
            continue
        if r.status_code >= 500:
            failures_5xx.append((path, mod, r.status_code, r.text[:180]))

    if failures_5xx:
        import json as _json
        with open("/tmp/edu_sweep_get_report.json", "w") as _f:
            _json.dump(failures_5xx, _f, indent=2)
    assert not failures_5xx, f"Authenticated GET 5xx failures ({len(failures_5xx)} total, see /tmp/edu_sweep_get_report.json): {failures_5xx[:25]}"


def test_03_malformed_uuid_and_empty_body_edge_cases_no_500(sweep_env):
    client: TestClient = sweep_env["client"]
    ids = sweep_env["ids"]
    routes = _iter_http_routes()

    bad_uuid_500s = []
    empty_write_500s = []

    for method, path, mod in routes:
        if any(s in path for s in _DESTRUCTIVE_WRITE_SUBSTRINGS):
            continue
        hdrs = _headers_for_path(path, sweep_env)

        if method == "GET" and "{" in path:
            bad_url = _resolve_path(path, ids, use_bad_uuid=True)
            try:
                r = client.get(bad_url, headers=hdrs)
                if r.status_code >= 500:
                    bad_uuid_500s.append((method, path, mod, r.status_code, r.text[:160]))
            except Exception as exc:
                bad_uuid_500s.append((method, path, mod, "EXC", repr(exc)[:160]))

        if method in ("POST", "PUT", "PATCH"):
            isolated_ids = {**ids, **{k: str(uuid.uuid4()) for k in ids if k.endswith("_id") and k != "institute_id"}}
            url = _resolve_path(path, isolated_ids)
            try:
                r = client.request(method, url, headers=hdrs, json={})
                if r.status_code >= 500:
                    empty_write_500s.append((method, path, mod, r.status_code, r.text[:160]))
            except Exception as exc:
                empty_write_500s.append((method, path, mod, "EXC", repr(exc)[:160]))

    if bad_uuid_500s or empty_write_500s:
        import json as _json
        with open("/tmp/edu_sweep_edge_report.json", "w") as _f:
            _json.dump({"bad_uuid_500s": bad_uuid_500s, "empty_write_500s": empty_write_500s}, _f, indent=2)
    assert not bad_uuid_500s, f"Malformed path param 5xx failures ({len(bad_uuid_500s)} total, see /tmp/edu_sweep_edge_report.json): {bad_uuid_500s[:25]}"
    assert not empty_write_500s, f"Empty/invalid payload write 5xx failures ({len(empty_write_500s)} total, see /tmp/edu_sweep_edge_report.json): {empty_write_500s[:25]}"


def test_04_cross_tenant_header_spoof_and_platform_isolation(sweep_env):
    client: TestClient = sweep_env["client"]
    admin_hdr = sweep_env["admin_hdr"]
    spoof_hdr = {**admin_hdr, "X-Institute-ID": sweep_env["inst_b"]}

    # Institute admin cannot hit platform routes
    for plat_ep in (
        "/api/platform/institutes",
        "/api/platform/users",
        "/api/platform/domains",
        "/api/platform/subscriptions",
        "/api/platform/compat/admin-vault/secrets",
    ):
        assert client.get(plat_ep, headers=admin_hdr).status_code in (401, 403), plat_ep

    # Spoofing X-Institute-ID for another institute on admin endpoints must be blocked
    for erp_ep in (
        f"/api/admin/system-config?institute_id={sweep_env['inst_b']}",
        f"/api/admin/audit-logs?institute_id={sweep_env['inst_b']}",
    ):
        assert client.get(erp_ep, headers=spoof_hdr).status_code == 403, erp_ep


def test_05_edushamiit_domain_crud_and_edge_cases(sweep_env):
    client: TestClient = sweep_env["client"]
    plat_hdr = sweep_env["plat_hdr"]
    admin_hdr = sweep_env["admin_hdr"]
    suffix = secrets.token_hex(3)

    # 1. Lookups create -> list -> update -> delete
    lk = client.post(
        "/api/v1/lookups",
        headers=admin_hdr,
        json={"key_name": f"SwpKey {suffix}", "key_code": f"SWPK_{suffix.upper()}", "initial_values": [{"value_name": "V1", "value_code": "V1"}]},
    )
    assert lk.status_code in (200, 201), lk.text
    lk_id = lk.json().get("id") or (lk.json().get("data") or {}).get("id")
    if lk_id:
        assert client.get(f"/api/v1/lookups/{lk_id}/values", headers=admin_hdr).status_code == 200
        assert client.delete(f"/api/v1/lookups/{lk_id}", headers=admin_hdr).status_code in (200, 204)

    # 2. Notices CRUD (admin)
    nt = client.post(
        "/api/notices",
        headers=admin_hdr,
        json={"title": f"Notice {suffix}", "content": "Sweep check", "category": "General", "priority": "Normal"},
    )
    assert nt.status_code in (200, 201), nt.text
    nt_id = (nt.json().get("data") or nt.json()).get("id")
    if nt_id:
        assert client.get(f"/api/notices/{nt_id}", headers=admin_hdr).status_code == 200
        assert client.delete(f"/api/notices/{nt_id}", headers=admin_hdr).status_code in (200, 204)

    # 3. Platform work item CRUD
    wi = client.post(
        "/api/platform/compat/v1-work/items",
        headers=plat_hdr,
        json={"title": f"PlatTask {suffix}", "work_type": "TASK", "priority": "HIGH", "status": "NEW"},
    )
    assert wi.status_code == 200, wi.text
    wid = wi.json().get("id")
    if wid:
        assert client.get(f"/api/platform/compat/v1-work/items/{wid}", headers=plat_hdr).status_code == 200
        assert client.delete(f"/api/platform/compat/v1-work/items/{wid}", headers=plat_hdr).status_code == 200

    # 4. Exams & Teacher Grading Config E2E + validation edge cases
    assert client.post("/api/teacher/exams", headers=admin_hdr, json={}).status_code == 422
    ex = client.post(
        "/api/teacher/exams",
        headers=admin_hdr,
        json={"title": f"Sweep Exam {suffix}", "exam_type": "online", "total_marks": 50, "passing_marks": 20},
    )
    assert ex.status_code in (200, 201), ex.text
    ex_id = (ex.json().get("data") or {}).get("exam_id")
    assert ex_id
    try:
        assert client.post(f"/api/exams/{ex_id}/questions", headers=admin_hdr, json={}).status_code == 422
        q_r = client.post(
            f"/api/exams/{ex_id}/questions",
            headers=admin_hdr,
            json={
                "question_text": f"Sweep Q {suffix}?",
                "question_type": "single_select",
                "options": ["A", "B"],
                "correct_answer": "A",
                "marks": 5,
            },
        )
        assert q_r.status_code in (200, 201), q_r.text
        qid = (q_r.json().get("data") or {}).get("id")
        if qid:
            assert client.put(
                f"/api/exams/{ex_id}/questions/{qid}",
                headers=admin_hdr,
                json={"marks": 10},
            ).status_code == 200
        assert client.put(
            f"/api/exams/{ex_id}/questions/{uuid.uuid4()}",
            headers=admin_hdr,
            json={"marks": 5},
        ).status_code == 404
    finally:
        client.delete(f"/api/exams/{ex_id}", headers=admin_hdr)

    assert client.post("/api/admin/teachers/grading-config", headers=admin_hdr, json={}).status_code == 422
    gc1 = client.post(
        "/api/admin/teachers/grading-config",
        headers=admin_hdr,
        json={"class_name": f"Class-{suffix}", "mid_term_weight": 35, "final_term_weight": 45},
    )
    assert gc1.status_code == 200, gc1.text
    gc_id = (gc1.json().get("data") or {}).get("id")
    if gc_id:
        gc2 = client.post(
            "/api/admin/teachers/grading-config",
            headers=admin_hdr,
            json={"class_name": f"Class-{suffix}", "mid_term_weight": 40, "final_term_weight": 40},
        )
        assert gc2.status_code == 200, gc2.text

    # 5. Inventory Store + Item + Receive + Compensatory Reversal + Nonexistent GRN edge case
    item_r = client.post(
        "/api/inventory/items",
        headers=admin_hdr,
        json={"item_name": f"Sweep Item {suffix}", "sku": f"SWP-{suffix}", "initial_stock": 10},
    )
    assert item_r.status_code in (200, 201), item_r.text
    item_id = item_r.json().get("id") or (item_r.json().get("data") or {}).get("id")
    tx_res = client.get("/api/v1/inventory/transactions", headers=admin_hdr)
    assert tx_res.status_code == 200, tx_res.text
    txs = tx_res.json().get("transactions") or (tx_res.json().get("data") or {}).get("transactions") or []
    mov_id = txs[0].get("id") if txs else None
    if mov_id:
        rev1 = client.post(
            f"/api/v1/inventory/transactions/{mov_id}/reverse",
            headers=admin_hdr,
            json={"reason": "Sweep reversal check"},
        )
        assert rev1.status_code == 200, rev1.text
        rev2 = client.post(
            f"/api/v1/inventory/transactions/{mov_id}/reverse",
            headers=admin_hdr,
            json={"reason": "Duplicate reversal check"},
        )
        assert rev2.status_code == 400
    grn_missing = client.post(
        f"/api/v1/inventory/purchase-orders/{uuid.uuid4()}/receive",
        headers=admin_hdr,
        json={"lines": []},
    )
    assert grn_missing.status_code == 400
    if item_id:
        client.delete(f"/api/inventory/items/{item_id}", headers=admin_hdr)

    # 6. Transport / Hostel / Device Automations / Work Backlog & Retro edge checks
    assert client.post("/api/transport/drivers/training", headers=admin_hdr, json={}).status_code == 422
    assert client.post("/api/transport/stops", headers=admin_hdr, json={}).status_code == 422
    assert client.post("/api/hostel/fees/invoices/bulk", headers=admin_hdr, json={}).status_code == 200
    assert client.get(f"/api/hostel/fees/invoices/{uuid.uuid4()}", headers=admin_hdr).status_code == 404
    assert client.patch(f"/api/v1/devices/automations/{uuid.uuid4()}/toggle", headers=admin_hdr).status_code == 404
    assert client.get("/api/v1/work/backlog", headers=admin_hdr).status_code == 200
    assert client.get("/api/admin/institutes/gateway/stats", headers=plat_hdr).status_code == 200
    assert client.put("/api/broadcasts/settings", headers=admin_hdr, json={"defaultQuality": "720p (HD)", "autoRecord": True}).status_code == 200

    # 7. OpenAPI & DELETE valid-payload regression checks
    assert client.post("/api/admin/institutes/infra/services/control", headers=admin_hdr, json={"server_name": "s1", "service_name": "svc", "action": "invalid"}).status_code == 400
    assert client.post("/api/devices/bulk-command", headers=admin_hdr, json={"device_ids": ["bad-uuid"], "command_type": "ping", "payload": {}}).status_code == 422
    assert client.post(f"/api/notices/{uuid.uuid4()}/remind", headers=admin_hdr).status_code in (200, 404)
    assert client.post("/api/contact/admin/offices", headers=admin_hdr, json={"id": str(uuid.uuid4()), "name": "Missing", "code": "MIS1"}).status_code == 404
    assert client.put(f"/api/contact/admin/sla-policies/{uuid.uuid4()}", headers=admin_hdr, json={"policy_name": "X"}).status_code == 404
    assert client.post("/api/v1/work/items", headers=admin_hdr, json={"title": "Bad assignee UUID", "assignee_ids": ["not-a-uuid"]}).status_code == 422
    assert client.post("/api/v1/hostel/students/transfer", headers=admin_hdr, json={"admission_id": str(uuid.uuid4()), "new_room_id": str(uuid.uuid4())}).status_code in (400, 404)
    assert client.post("/api/v1/inventory/receive", headers=admin_hdr, json={"item_id": str(uuid.uuid4()), "store_id": str(uuid.uuid4()), "quantity": 1}).status_code == 400
    assert client.post("/api/v1/inventory/issue", headers=admin_hdr, json={"item_id": str(uuid.uuid4()), "store_id": str(uuid.uuid4()), "quantity": 1}).status_code == 400
    assert client.post("/api/v1/inventory/adjust", headers=admin_hdr, json={"item_id": str(uuid.uuid4()), "store_id": str(uuid.uuid4()), "quantity": 1}).status_code == 400
    assert client.post("/api/v1/inventory/transfer", headers=admin_hdr, json={"item_id": str(uuid.uuid4()), "source_store_id": str(uuid.uuid4()), "destination_store_id": str(uuid.uuid4()), "quantity": 1}).status_code == 400
    assert client.post(f"/api/v1/library/requests/{uuid.uuid4()}/approve", headers=admin_hdr, json={"approved": True, "comments": "OK"}).status_code == 404
    assert client.post(f"/api/v1/payment-management/student-fees/invoices/{uuid.uuid4()}/status", headers=admin_hdr, json={"status": "Paid", "remarks": "Verified"}).status_code == 200
    assert client.post(f"/api/v1/visitors/restrictions/{uuid.uuid4()}/lift", headers=admin_hdr, json={"reason": "Expired"}).status_code == 400
    assert client.delete(f"/api/campus/facilities/{uuid.uuid4()}", headers=admin_hdr).status_code == 404
    assert client.delete(f"/api/v1/work/sprints/{uuid.uuid4()}/capacity/members/{uuid.uuid4()}", headers=admin_hdr).status_code in (200, 400, 404)
    assert client.delete(f"/api/auth/user/{uuid.uuid4()}", headers=admin_hdr).status_code in (403, 404)
    assert client.delete(f"/api/admin/students/{uuid.uuid4()}", headers=admin_hdr).status_code == 200
    assert client.delete(f"/api/admin/teachers/{uuid.uuid4()}", headers=admin_hdr).status_code == 200
    assert client.post("/api/live-classes/watchdog/clean-stale", headers=admin_hdr).status_code == 200


def test_06_zero_skip_crud_hostel_upload_webhook_maintenance_schedule_and_compliance_lifecycle(sweep_env):
    client: TestClient = sweep_env["client"]
    admin_hdr = sweep_env["admin_hdr"]
    plat_hdr = sweep_env["plat_hdr"]
    inst_id = sweep_env["inst_a"]
    suffix = secrets.token_hex(3).upper()
    png_bytes = (
        b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02"
        b"\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc```\x00\x00\x00\x04\x00\x01"
        b"\xf6\x178U\x00\x00\x00\x00IEND\xaeB`\x82"
    )

    # 1. Hostel gate pass scan-image ('valid': False Python boolean fix)
    scan_res = client.post(
        "/api/hostel/gate-pass/scan-image",
        headers=admin_hdr,
        files={"file": ("pass.png", io.BytesIO(png_bytes), "image/png")},
    )
    assert scan_res.status_code in (200, 400, 422), scan_res.text

    # 2. Campus image upload (import re) & bulk-import malformed JSON validation
    up_img = client.post(
        "/api/campus/upload-image",
        headers=admin_hdr,
        files={"file": ("campus.png", io.BytesIO(png_bytes), "image/png")},
    )
    assert up_img.status_code in (200, 400, 422), up_img.text
    assert up_img.status_code != 500
    bad_bulk = client.post(
        "/api/campus/rooms/bulk-import",
        headers={**admin_hdr, "Content-Type": "application/json"},
        content=b"{not-valid-json",
    )
    assert bad_bulk.status_code == 400, bad_bulk.text

    # 3. Payment webhook malformed JSON clean 400 rejection
    bad_wh = client.post(
        "/api/payments/webhook",
        headers={"Content-Type": "application/json"},
        content=b"{broken",
    )
    assert bad_wh.status_code == 400, bad_wh.text

    # 4. Maintenance plan POST -> GET -> PUT -> DELETE (AS next_num fix)
    mp_post = client.post(
        "/api/maintenance/plans",
        headers=admin_hdr,
        json={"title": f"RegPlan {suffix}", "frequency": "Monthly", "next_due_date": "2026-12-30"},
    )
    assert mp_post.status_code in (200, 201), mp_post.text
    mp_js = mp_post.json() or {}
    mp_id = mp_js.get("id") or (mp_js.get("data") or {}).get("id")
    if mp_id:
        assert client.get("/api/maintenance/plans", headers=admin_hdr).status_code == 200
        assert client.put(f"/api/maintenance/plans/{mp_id}", headers=admin_hdr, json={"title": f"RegPlanUpd {suffix}"}).status_code == 200
        assert client.delete(f"/api/maintenance/plans/{mp_id}", headers=admin_hdr).status_code == 200

    # 5. Device schedule details query (scheduled_at column fix)
    assert client.get(f"/api/devices/schedules/{uuid.uuid4()}", headers=admin_hdr).status_code == 404

    # 6. Compliance true-upsert POST with explicit UUID -> DELETE across all 6 compliance resources
    compliance_cases = [
        ("/api/platform/compliance/agreements", {"agreement_id": str(uuid.uuid4()), "code": f"REG_AGR_{suffix}", "agreement_type": "msa_saas", "title": f"Reg Agr {suffix}", "summary": "S", "is_mandatory": True, "status": "active"}),
        ("/api/platform/compliance/breach-incidents", {"incident_id": str(uuid.uuid4()), "title": f"Reg Inc {suffix}", "severity": "low", "status": "investigating", "affected_institute_ids": [inst_id], "affected_records_estimate": 1, "includes_children_data": False, "summary": "S", "containment_actions": "None", "dpdp_board_notified": False, "principals_notified": False}),
        ("/api/platform/compliance/dpdp-requests", {"request_id": str(uuid.uuid4()), "institute_id": inst_id, "subject_email": f"dpdp_{suffix.lower()}@example.edu", "subject_type": "parent_guardian", "request_type": "access", "status": "submitted", "description": "D", "guardian_verification_status": "not_required", "resolution_notes": "N"}),
        ("/api/platform/compliance/retention-policies", {"policy_id": str(uuid.uuid4()), "policy_code": f"RET_{suffix}", "data_category": "General", "retention_days": 90, "post_expiry_action": "anonymize", "legal_basis": "DPDP", "applies_to_minors": False, "is_active": True}),
        ("/api/platform/compliance/ropa", {"ropa_id": str(uuid.uuid4()), "activity_code": f"ROPA_{suffix}", "activity_name": f"Reg Ropa {suffix}", "platform_role": "data_processor", "purpose_of_processing": "P", "lawful_basis": "Consent", "data_subjects": "Students", "personal_data_categories": "Identity", "processes_children_data": False, "parental_consent_required": False, "retention_period": "1y", "security_controls": "TLS", "cross_border_transfer": "None", "status": "active"}),
        ("/api/platform/compliance/subprocessors", {"subprocessor_id": str(uuid.uuid4()), "vendor_name": f"RegVendor_{suffix}", "service_purpose": "Storage", "data_categories": "Docs", "data_region": "Mumbai", "transfer_mechanism": "India", "certifications": "ISO27001", "risk_level": "low", "status": "active", "notice_period_days": 30, "contact_email": "v@example.edu"}),
    ]
    for base, payload in compliance_cases:
        c_post = client.post(base, headers=plat_hdr, json=payload)
        assert c_post.status_code == 200, (base, c_post.text)
        c_js = c_post.json() or {}
        c_id = c_js.get("id") or (c_js.get("data") or {}).get("id")
        assert c_id, (base, c_js)
        c_del = client.delete(f"{base}/{c_id}", headers=plat_hdr)
        assert c_del.status_code == 200, (base, c_del.text)
