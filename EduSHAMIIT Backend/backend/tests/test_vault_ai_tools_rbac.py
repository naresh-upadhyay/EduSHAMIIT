"""
Tests for Partner/Admin Vault AI provider sync, Grok/Gemini/Groq routing,
strict Partner Tenant Isolation + RBAC AI tool gating, and zero destructive permissions.
"""
import asyncio
import json

from app.agents.router import (
    get_candidate_chain,
    get_grok_key,
    is_grok_key_valid,
)
from app.services.platform_ai_tools import (
    PLATFORM_TOOL_SPECS,
    build_platform_ai_tools,
    build_platform_system_prompt,
    run_platform_ai_chat,
)
from app.services.supabase_client import _normalize_vault_secret_map


FORBIDDEN_DESTRUCTIVE_KEYWORDS = (
    "delete",
    "remove",
    "drop",
    "purge",
    "revoke",
    "suspend",
    "terminate",
    "reveal",
    "create",
    "update",
    "upsert",
    "rotate",
    "assign_role",
    "refund",
)


def test_vault_normalization_supports_grok_and_ai_providers():
    resolved = _normalize_vault_secret_map([
        ("2026-01-01", "XAI_API_KEY", "xai-partner-key-123456"),
        ("2026-01-01", "GEMINI_API_KEY", "AIzaSyPartnerKey12345678"),
        ("2026-01-01", "GROQ_API_KEY", "gsk_partner_key_123456"),
        ("2026-01-01", "AI_PROVIDER_PRIORITY", "grok,gemini,groq"),
    ])
    assert resolved["XAI_API_KEY"] == "xai-partner-key-123456"
    assert resolved["GROK_API_KEY"] == "xai-partner-key-123456"
    assert resolved["GEMINI_API_KEY"] == "AIzaSyPartnerKey12345678"
    assert resolved["GROQ_API_KEY"] == "gsk_partner_key_123456"


def test_router_activates_only_configured_providers_including_grok():
    secrets = {
        "GROK_API_KEY": "xai-valid-partner-key-9876",
        "AI_PROVIDER_PRIORITY": "grok,gemini,groq",
    }
    assert is_grok_key_valid(get_grok_key(resolved_secrets=secrets))
    chain = get_candidate_chain(resolved_secrets=secrets)
    providers = [c["provider"] for c in chain]
    assert "Grok" in providers
    assert providers[0] == "Grok"


def test_partner_tenant_scope_and_zero_destructive_tools():
    partner_owner = {
        "id": "00000000-0000-0000-0000-000000000010",
        "partner_id": "11111111-1111-1111-1111-111111111111",
        "is_platform_owner": True,
        "is_root_platform_owner": False,
        "permissions": [],
    }
    tools, granted, denied = build_platform_ai_tools(partner_owner)
    assert not denied
    assert len(granted) == len(PLATFORM_TOOL_SPECS)
    for t in tools:
        assert not any(bad in t.name.lower() for bad in FORBIDDEN_DESTRUCTIVE_KEYWORDS), f"Destructive tool found: {t.name}"


def test_rbac_filters_partner_staff_tools_by_exact_permissions():
    staff_actor = {
        "id": "00000000-0000-0000-0000-000000000020",
        "partner_id": "11111111-1111-1111-1111-111111111111",
        "is_platform_owner": False,
        "is_root_platform_owner": False,
        "roles": ["PARTNER_BILLING"],
        "permissions": ["platform.subscriptions.read"],
    }
    tools, granted, denied = build_platform_ai_tools(staff_actor)
    assert set(granted) == {"list_subscriptions_summary", "get_ui_navigation_guide"}
    assert "list_support_tickets" in denied
    assert "get_vault_ai_health" in denied
    assert "search_institutes" in denied


def test_partner_tool_call_forwards_partner_id_isolation(monkeypatch):
    captured = {}

    async def fake_sp(name, fmt, args):
        captured["name"] = name
        captured["args"] = args
        return {"total": 1, "institutes": [{"name": "Partner Alpha School"}]}

    monkeypatch.setattr("app.services.platform_ai_tools.call_sp", fake_sp)
    partner_actor = {
        "id": "00000000-0000-0000-0000-000000000021",
        "partner_id": "22222222-2222-2222-2222-222222222222",
        "is_platform_owner": False,
        "is_root_platform_owner": False,
        "permissions": ["platform.institutes.read"],
    }
    tools, _, _ = build_platform_ai_tools(partner_actor)
    search_tool = next(t for t in tools if t.name == "search_institutes")
    res = json.loads(asyncio.run(search_tool.ainvoke({"search": "Alpha"})))
    assert res["authorized"] is True
    assert captured["name"] == "fn_ai_platform_search_institutes"
    assert "22222222-2222-2222-2222-222222222222" in captured["args"]
    assert captured["args"][-1] is False  # p_is_root MUST be False


def test_partner_ai_chat_graceful_when_no_keys(monkeypatch):
    async def fake_resolve(_actor):
        return {}

    async def fake_sp(name, *_args, **_kwargs):
        return {"kpis": {"total_institutes": 2, "active_institutes": 2, "trial_institutes": 0, "mrr": 9000, "open_tickets": 0}}

    monkeypatch.setattr("app.services.platform_ai_tools.resolve_platform_ai_secrets", fake_resolve)
    monkeypatch.setattr("app.services.platform_ai_tools.call_sp", fake_sp)
    monkeypatch.setattr("app.agents.router.os.getenv", lambda k, d="": "")

    actor = {
        "id": "00000000-0000-0000-0000-000000000010",
        "partner_id": "11111111-1111-1111-1111-111111111111",
        "is_platform_owner": True,
        "is_root_platform_owner": False,
        "permissions": [],
    }
    res = asyncio.run(run_platform_ai_chat(actor=actor, prompt="Show my KPIs"))
    assert "[Partner Vault](/platform/vault)" in res["reply"]
