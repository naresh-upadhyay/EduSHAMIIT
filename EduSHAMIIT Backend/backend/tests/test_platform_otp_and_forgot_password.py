import pytest
from fastapi.testclient import TestClient

from app.main import app


def test_platform_otp_login_and_forgot_password_flow(monkeypatch):
    from app.services import platform_otp_service as svc

    sent_codes = []
    store = []

    class FakeEmail:
        def send_otp_email(self, to_email, otp, user_name=None):
            sent_codes.append(("reset", to_email, otp))
            return True

        def send_login_otp_email(self, to_email, otp, user_name=None):
            sent_codes.append(("login", to_email, otp))
            return True

        def send_password_reset_confirmation(self, to_email, user_name=None):
            sent_codes.append(("confirm", to_email, None))
            return True

    async def fake_exec_sql(sql, params=(), fetch=True):
        s = " ".join(sql.split())
        if "FROM public.platform_users" in s:
            ident = str(params[0]).lower()
            if ident in ("plat@shamiit.com", "10000000-0000-0000-0000-000000000099"):
                return [
                    {
                        "id": "10000000-0000-0000-0000-000000000099",
                        "email": "plat@shamiit.com",
                        "full_name": "Platform QA",
                        "phone": "9999999999",
                        "status": "active",
                        "is_platform_owner": True,
                        "mfa_enabled": False,
                        "mfa_secret_enc": None,
                        "mfa_backup_codes": [],
                    }
                ]
            return []
        if "SELECT COUNT(*)::int AS cnt FROM public.platform_auth_otps" in s:
            return [{"cnt": 0}]
        if "UPDATE public.platform_auth_otps SET status = 'used'" in s:
            for r in store:
                if len(params) == 1 and r["id"] == params[0]:
                    r["status"] = "used"
                elif len(params) == 2 and r["purpose"] == params[0] and r["email"] == params[1] and r["status"] == "pending":
                    r["status"] = "used"
            return []
        if "INSERT INTO public.platform_auth_otps" in s:
            rid = f"otp-{len(store) + 1}"
            store.append(
                {
                    "id": rid,
                    "scope": "platform",
                    "purpose": params[0],
                    "user_id": params[1],
                    "email": params[2],
                    "otp_code": params[3],
                    "status": "pending",
                    "expires_at": params[4],
                }
            )
            return [{"id": rid}]
        if "SELECT id::text, expires_at FROM public.platform_auth_otps" in s:
            purpose, email, code, statuses = params[0], params[1], params[2], params[3]
            for r in reversed(store):
                if r["purpose"] == purpose and r["email"] == email and r["otp_code"] == code and r["status"] in statuses:
                    return [{"id": r["id"], "expires_at": r["expires_at"]}]
            return []
        if "SELECT expires_at FROM public.platform_auth_otps" in s:
            purpose, email, statuses = params[0], params[1], params[2]
            for r in reversed(store):
                if r["purpose"] == purpose and r["email"] == email and r["status"] in statuses:
                    return [{"expires_at": r["expires_at"]}]
            return []
        if "UPDATE public.platform_auth_otps SET status =" in s:
            new_status, rid = params[0], params[1]
            for r in store:
                if r["id"] == rid:
                    r["status"] = new_status
            return []
        if "FROM auth.users" in s:
            return [{"id": "10000000-0000-0000-0000-000000000099"}]
        return []

    async def fake_call_sp(fn_name, arg_casts="", params=()):
        if fn_name == "fn_platform_resolve_identity":
            return {
                "id": "10000000-0000-0000-0000-000000000099",
                "email": "plat@shamiit.com",
                "full_name": "Platform QA",
                "status": "active",
                "is_platform_user": True,
                "is_platform_owner": True,
                "mfa_enabled": False,
                "roles": [{"code": "platform_owner", "is_system_owner": True}],
                "permissions": ["*"],
            }
        if fn_name == "fn_platform_register_login_session":
            return {"session_id": "sess-qa-1", "is_suspicious": False}
        return None

    async def fake_audit(*args, **kwargs):
        return None

    monkeypatch.setenv("TESTING", "1")
    svc._TABLE_READY = True
    monkeypatch.setattr(svc, "exec_sql", fake_exec_sql)
    monkeypatch.setattr(svc, "get_email_service", lambda: FakeEmail())

    from app.platform import auth as platform_auth_mod
    monkeypatch.setattr(platform_auth_mod, "call_sp", fake_call_sp)
    monkeypatch.setattr(platform_auth_mod, "record_platform_audit", fake_audit)
    monkeypatch.setattr("app.services.domain_service.assert_domain_tenant_match", lambda *a, **kw: None)

    with TestClient(app) as client:
        # Unknown user rejected
        r404 = client.post("/api/platform/auth/send-otp", json={"identifier": "nobody@shamiit.com"})
        assert r404.status_code == 404

        # Forgot password -> Send OTP -> Verify bad OTP fails -> Verify good OTP -> Reset password
        r_send = client.post("/api/platform/auth/send-otp", json={"identifier": "plat@shamiit.com"})
        assert r_send.status_code == 200, r_send.text
        reset_otp = sent_codes[-1][2]

        r_bad = client.post("/api/platform/auth/verify-otp", json={"identifier": "plat@shamiit.com", "otp": "000000"})
        assert r_bad.status_code == 400

        r_ok = client.post("/api/platform/auth/verify-otp", json={"identifier": "plat@shamiit.com", "otp": reset_otp})
        assert r_ok.status_code == 200, r_ok.text

        r_weak = client.post("/api/platform/auth/reset-password", json={"identifier": "plat@shamiit.com", "otp": reset_otp, "new_password": "weak"})
        assert r_weak.status_code == 400

        r_reset = client.post("/api/platform/auth/reset-password", json={"identifier": "plat@shamiit.com", "otp": reset_otp, "new_password": "PlatNewPass#2026!"})
        assert r_reset.status_code == 200, r_reset.text

        # Re-using consumed OTP must fail
        r_reuse = client.post("/api/platform/auth/reset-password", json={"identifier": "plat@shamiit.com", "otp": reset_otp, "new_password": "PlatNewPass#2026!"})
        assert r_reuse.status_code == 400

        # Login with OTP -> wrong code fails -> right code returns bearer token
        r_lsend = client.post("/api/platform/auth/send-login-otp", json={"identifier": "plat@shamiit.com"})
        assert r_lsend.status_code == 200, r_lsend.text
        login_otp = sent_codes[-1][2]

        assert client.post("/api/platform/auth/verify-login-otp", json={"identifier": "plat@shamiit.com", "otp": "999999"}).status_code == 400
        r_login = client.post("/api/platform/auth/verify-login-otp", json={"identifier": "plat@shamiit.com", "otp": login_otp})
        assert r_login.status_code == 200, r_login.text
        assert r_login.json()["data"]["token"]


def test_dynamic_vault_smtp_ssl_tls_and_scoped_override(monkeypatch):
    from app.services import email_service as emod
    from app.services import supabase_client as sc

    monkeypatch.delenv("TESTING", raising=False)
    monkeypatch.delenv("EMAIL_SANDBOX_MODE", raising=False)

    monkeypatch.setattr(
        sc,
        "load_active_vault_secrets_sync",
        lambda: {
            "SMTP_HOST": "mail.shamiit.com",
            "SMTP_PORT": "465",
            "SMTP_ENCRYPTION": "SSL_TLS",
            "SMTP_USER": "support@shamiit.com",
            "SMTP_PASS": "secret123",
            "SMTP_PASSWORD": "secret123",
            "EMAIL_FROM": "support@shamiit.com",
            "SMTP_SENDER_NAME": "EduSHAMIIT",
            "ADMIN_SMTP_USER": "admin-mailer@shamiit.com",
        },
    )

    ssl_calls = []

    class _FakeSSL:
        def __init__(self, host, port, timeout=15):
            ssl_calls.append(("init", host, port))

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def login(self, u, p):
            ssl_calls.append(("login", u, p))

        def send_message(self, msg):
            ssl_calls.append(("send", msg["From"], msg["To"]))
            return {}

    monkeypatch.setattr(emod.smtplib, "SMTP_SSL", _FakeSSL)

    svc = emod.EmailService()
    assert svc.send_otp_email("plat@shamiit.com", "123456", "Plat") is True
    assert ("init", "mail.shamiit.com", 465) in ssl_calls
    assert ("login", "support@shamiit.com", "secret123") in ssl_calls

    tok = emod.smtp_scope_ctx.set("admin")
    try:
        assert svc.send_login_otp_email("admin@shamiit.com", "654321", "Admin") is True
        assert ("login", "admin-mailer@shamiit.com", "secret123") in ssl_calls
    finally:
        emod.smtp_scope_ctx.reset(tok)

    monkeypatch.setattr(sc, "load_active_vault_secrets_sync", lambda: {})
    monkeypatch.delenv("SMTP_PASS", raising=False)
    monkeypatch.delenv("SMTP_PASSWORD", raising=False)
    monkeypatch.setattr(emod.settings, "SMTP_PASSWORD", "")
    assert svc.send_otp_email("admin@shamiit.com", "123456") is False
