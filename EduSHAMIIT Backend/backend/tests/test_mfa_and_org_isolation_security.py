"""Security E2E tests for strict TOTP expiry/replay & multi-partner isolation (EduSHAMIIT)."""

from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import struct
import sys
import time
from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from app.platform import auth as p_auth
from app.services import domain_service, mfa_sync_service as mfa


def _gen_totp_for_counter(secret: str, counter: int) -> str:
    padded = secret.strip().upper()
    padded += "=" * ((8 - len(padded) % 8) % 8)
    key = base64.b32decode(padded)
    msg = struct.pack(">Q", counter)
    digest = hmac.new(key, msg, hashlib.sha1).digest()
    pos = digest[-1] & 0x0F
    truncated = struct.unpack(">I", digest[pos : pos + 4])[0] & 0x7FFFFFFF
    return f"{truncated % 1000000:06d}"


def test_edu_totp_rejects_expired_future_and_replayed_codes(monkeypatch):
    monkeypatch.delenv("MFA_TOTP_WINDOW", raising=False)
    secret = "JBSWY3DPEHPK3PXP"
    now_step = int(time.time() // 30)

    current_code = _gen_totp_for_counter(secret, now_step)
    expired_prev_code = _gen_totp_for_counter(secret, now_step - 1)
    future_code = _gen_totp_for_counter(secret, now_step + 1)

    assert mfa.verify_totp_code(secret, current_code) is True
    assert mfa.verify_totp_code(secret, expired_prev_code) is False
    assert mfa.verify_totp_code(secret, future_code) is False
    assert p_auth._verify_totp(secret, expired_prev_code) is False

    async def fake_resolve(email):
        return {"enabled": True, "secret": secret, "secrets": [secret], "backup_codes": ["ZZYY1122"], "sources": ["test"]}

    async def fake_exec_sql(sql, params=(), fetch=False):
        return []

    monkeypatch.setattr(mfa, "resolve_effective_mfa_state", fake_resolve)
    monkeypatch.setattr(mfa, "exec_sql", fake_exec_sql)
    monkeypatch.setitem(sys.modules, "app.services.redis_client", SimpleNamespace(get_redis=lambda: None))
    mfa._USED_TOTP_STEPS.clear()

    email = "edu-strict-mfa@example.org"
    assert asyncio.run(mfa.verify_effective_mfa_code(email, expired_prev_code)) is None
    assert asyncio.run(mfa.verify_effective_mfa_code(email, future_code)) is None
    assert asyncio.run(mfa.verify_effective_mfa_code(email, current_code)) == "totp"
    # Replay MUST fail
    assert asyncio.run(mfa.verify_effective_mfa_code(email, current_code)) is None
    # Single-use backup succeeds
    assert asyncio.run(mfa.verify_effective_mfa_code(email, "zzyy1122")) == "backup"


def test_edu_multi_partner_user_blocked_from_3rd_partner_even_if_root_uuid(monkeypatch):
    p1 = "11111111-1111-1111-1111-111111111111"
    p2 = "22222222-2222-2222-2222-222222222222"
    p3 = "33333333-3333-3333-3333-333333333333"
    root_uid = "00000000-0000-0000-0000-000000000001"

    tenants = {
        "partner1.example.org": {"is_partner_domain": True, "portal_type": "partner", "partner_id": p1},
        "partner2.example.org": {"is_partner_domain": True, "portal_type": "partner", "partner_id": p2},
        "partner3.example.org": {"is_partner_domain": True, "portal_type": "partner", "partner_id": p3},
    }

    async def fake_resolve_tenant(host):
        return tenants.get(host)

    from app.services import db_pool

    async def fake_exec_sql(sql, params=(), fetch=True):
        return [{"partner_id": p1}, {"partner_id": p2}]

    monkeypatch.setattr(domain_service, "resolve_tenant_by_host", fake_resolve_tenant)
    monkeypatch.setattr(db_pool, "exec_sql", fake_exec_sql)

    # Partner 1 allowed
    monkeypatch.setattr(domain_service, "extract_request_hostname", lambda req: ("partner1.example.org", "host"))
    ident1 = {"partner_id": p1}
    asyncio.run(p_auth._enforce_partner_domain_user(SimpleNamespace(headers={}), "user-multi", ident1))
    assert ident1["partner_id"] == p1

    # Partner 2 allowed
    monkeypatch.setattr(domain_service, "extract_request_hostname", lambda req: ("partner2.example.org", "host"))
    ident2 = {"partner_id": p1}
    asyncio.run(p_auth._enforce_partner_domain_user(SimpleNamespace(headers={}), "user-multi", ident2))
    assert ident2["partner_id"] == p2

    # Partner 3 BLOCKED (even for regular multi-partner user)
    monkeypatch.setattr(domain_service, "extract_request_hostname", lambda req: ("partner3.example.org", "host"))
    with pytest.raises(HTTPException) as exc_p3:
        asyncio.run(p_auth._enforce_partner_domain_user(SimpleNamespace(headers={}), "user-multi", {"partner_id": p1}))
    assert exc_p3.value.status_code == 403

    # Partner 3 ALSO BLOCKED even with root UUID 0000...0001 if not assigned to Partner 3!
    with pytest.raises(HTTPException) as exc_root:
        asyncio.run(p_auth._enforce_partner_domain_user(SimpleNamespace(headers={}), root_uid, {"partner_id": p1}))
    assert exc_root.value.status_code == 403
