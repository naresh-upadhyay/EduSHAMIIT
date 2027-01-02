"""
End-to-end & unit tests for EduSHAMIIT Vault AI key resolution,
Partner vs Institute multi-portal public sales prompts (zero cross-tenant leaks),
working-hours ring handover while keeping AI active, and Partner Live Chat isolation.
"""
import asyncio

from langchain_core.messages import AIMessage
from langchain_core.runnables import RunnableLambda

from app.agents.prompts import get_public_support_system_prompt
from app.agents.router import get_candidate_chain
from app.api import live_chat as lc
from app.services import supabase_client as sc
from app.services.langchain_agent import (
    generate_handover_to_ai_greeting,
    process_public_support_message,
)


def test_vault_friendly_aliases_and_partner_scoped_runtime_merge(monkeypatch):
    sc.invalidate_vault_secret_cache()
    resolved = sc._normalize_vault_secret_map([
        ("2026-01-01", "GOOGLE_GEMINI_API_KEY", "AIzaSyEduAliasKey123456789"),
        ("2026-01-01", "GROQ_KEY", "gsk_edufriendly_1234567890"),
        ("2026-01-01", "DEFAULT_AI_PROVIDER", "groq,gemini"),
    ])
    assert resolved["GEMINI_API_KEY"] == "AIzaSyEduAliasKey123456789"
    assert resolved["GROQ_API_KEY"] == "gsk_edufriendly_1234567890"
    assert resolved["AI_PROVIDER_PRIORITY"] == "groq,gemini"

    seen_pid = {}

    def fake_runtime(user_id=None, partner_id=None, force=False):
        seen_pid["partner_id"] = partner_id
        return {
            "GEMINI_API_KEY": "AIzaSyPartnerScopedVaultKey12345",
            "AI_PROVIDER_PRIORITY": "gemini,groq",
        }

    monkeypatch.setattr(sc, "resolve_runtime_ai_vault_secrets_sync", fake_runtime)
    monkeypatch.setenv("TESTING", "0")
    chain = get_candidate_chain(partner_id="22222222-2222-2222-2222-222222222222")
    assert seen_pid["partner_id"] == "22222222-2222-2222-2222-222222222222"
    assert chain and chain[0]["provider"] == "Gemini"
    gemini_llm = chain[0]["llm"]
    api_key_obj = getattr(gemini_llm, "google_api_key", None)
    key_str = api_key_obj.get_secret_value() if hasattr(api_key_obj, "get_secret_value") else str(api_key_obj or "")
    assert key_str == "AIzaSyPartnerScopedVaultKey12345"
    monkeypatch.setenv("TESTING", "1")
    sc.invalidate_vault_secret_cache()


def test_partner_and_institute_prompts_strictly_tailored():
    partner_prompt = get_public_support_system_prompt(
        institution_name="EduSHAMIIT",
        portal_scope="partner",
        public_facts="Partner Portal: EduSHAMIIT",
        has_prior_agent_turns=False,
    )
    assert "mental peace" in partner_prompt.lower()
    assert "leaderboard" in partner_prompt.lower()
    assert "hostel" in partner_prompt.lower()
    assert "NEVER" in partner_prompt

    inst_prompt = get_public_support_system_prompt(
        institution_name="Sunrise Global Academy",
        portal_scope="institute",
        public_facts="Verified Facilities: Robotics Lab, Smart Classrooms",
        has_prior_agent_turns=True,
    )
    assert "Sunrise Global Academy" in inst_prompt
    assert "LMS" in inst_prompt
    assert "live" in inst_prompt.lower()
    assert "leaderboard" in inst_prompt.lower()
    assert "live student tracking" in inst_prompt.lower()
    assert "Verified Facilities: Robotics Lab" in inst_prompt
    assert "AGENT-TO-AI HANDOVER CONTINUITY" in inst_prompt


def test_partner_scope_resolution_and_public_facts_isolation(monkeypatch):
    # Partner admin only sees their own partner_id, root platform owner has None (global view)
    assert lc._resolve_partner_scope_id({
        "id": "p-1",
        "partner_id": "11111111-1111-1111-1111-111111111111",
        "is_root_platform_owner": False,
        "role": "partner_owner",
    }) == "11111111-1111-1111-1111-111111111111"
    assert lc._resolve_partner_scope_id({
        "id": "root-1",
        "is_root_platform_owner": True,
        "is_platform_owner": True,
    }) is None

    async def fake_exec_sql(sql, params=None, fetch=True):
        s = sql.lower()
        if "from public.institutes" in s:
            return [{"name": "Oakridge Academy", "address": "MG Road", "phone": "080-1234", "owner_email": "info@oakridge.edu", "pid": "33333333-3333-3333-3333-333333333333"}]
        if "from public.campuses" in s:
            return [{"name": "Main Campus", "city": "Bengaluru"}]
        if "from public.public_website_configs" in s:
            return [{"brand_name": "Oakridge", "tagline": "Future Ready Education", "hero_title": "Welcome", "hero_subtitle": "Explore"}]
        if "from public.federated_partners" in s:
            return [{"company_name": "EduPartner Pro", "website_url": "https://partner.example.com"}]
        return []

    monkeypatch.setattr(lc, "exec_sql", fake_exec_sql)
    scope, facts, pid = asyncio.run(lc._build_edu_public_portal_facts("44444444-4444-4444-4444-444444444444", None))
    assert scope == "institute"
    assert "Oakridge Academy" in facts
    assert "Main Campus" in facts
    assert pid == "33333333-3333-3333-3333-333333333333"

    p_scope, p_facts, p_pid = asyncio.run(lc._build_edu_public_portal_facts(None, "33333333-3333-3333-3333-333333333333"))
    assert p_scope == "partner"
    assert "EduSHAMIIT" in p_facts
    assert "EduPartner Pro" in p_facts
    assert p_pid == "33333333-3333-3333-3333-333333333333"


def test_agent_to_ai_handback_context_continuity(monkeypatch):
    seen_messages = []

    def fake_llm_invoke(prompt_val):
        msgs = prompt_val.to_messages() if hasattr(prompt_val, "to_messages") else list(prompt_val)
        seen_messages.extend(msgs)
        return AIMessage(
            content="Admissions Counsellor already confirmed live GPS tracking, LMS quizzes, and leaderboards. Would you like to book a campus tour?"
        )

    fake_llm = RunnableLambda(fake_llm_invoke)
    monkeypatch.setattr(
        "app.agents.router.get_candidate_chain",
        lambda **_k: [{"provider": "Gemini", "model": "gemini-2.5-flash", "llm": fake_llm}],
    )

    history = [
        {"sender_type": "VISITOR", "sender_name": "Parent", "body_text": "Does Oakridge have live bus tracking and LMS quizzes?"},
        {"sender_type": "AGENT", "sender_name": "Admissions Counsellor", "body_text": "Yes, live GPS transport alerts, LMS practice quizzes, and student performance leaderboards are included."},
    ]

    async def _run():
        chunks = []
        async for ev in process_public_support_message(
            question="What was the next step?",
            institute_id="44444444-4444-4444-4444-444444444444",
            history=history,
            knowledge_chunks=[],
            ai_config={"assistant_name": "EduAI"},
            institution_info={"name": "Oakridge Academy"},
            visitor_name="Parent",
            portal_scope="institute",
            public_facts="Oakridge Academy verified facts",
            stream=False,
        ):
            chunks.append(ev)
        greeting, used_model = await generate_handover_to_ai_greeting(
            history=history,
            ai_config={"assistant_name": "EduAI"},
            institution_info={"name": "Oakridge Academy"},
            visitor_name="Parent",
            agent_name="Admissions Counsellor",
            portal_scope="institute",
        )
        return chunks, greeting, used_model

    chunks, greeting, used_model = asyncio.run(_run())
    full_reply = "".join(c["content"] for c in chunks if c.get("type") == "text")
    assert "Admissions Counsellor" in full_reply
    assert any("[Live Agent - Admissions Counsellor]" in str(getattr(m, "content", "")) for m in seen_messages)
    assert any("AGENT-TO-AI HANDOVER CONTINUITY" in str(getattr(m, "content", "")) for m in seen_messages)
    assert greeting
    assert used_model == "gemini-2.5-flash"


def test_partner_vs_institute_kb_isolation_and_bulk_studio_actions(monkeypatch):
    from fastapi.testclient import TestClient
    from app.main import app
    from app.middleware.auth import get_current_user

    sp_calls = []
    exec_calls = []

    async def fake_call_sp(name, casts="", params=()):
        sp_calls.append((name, params))
        if name == "fn_lc_admin_list_knowledge_base":
            inst_id, pid = params
            if pid and not inst_id:
                return [{"id": "kb-p1", "title": "Partner Hostel & Payroll Suite", "portal_scope": "partner"}]
            return [{"id": "kb-i1", "title": "School Admissions & Live Tracking", "portal_scope": "institute"}]
        if name == "fn_lc_admin_seed_recommended_kb":
            inst_id, pid, scope, _actor = params
            return {"success": True, "portal_scope": scope, "added_count": 6, "total_count": 6}
        if name == "fn_lc_public_search_knowledge":
            return [{"id": "kb-p1", "title": "Partner Hostel & Payroll Suite", "summary": "Zero manual reconciliation", "content": "Automate fee collection and staff leaderboards.", "score": 0.91}]
        if name == "fn_lc_admin_get_config":
            return {"draft_config": {"ai": {"assistant_name": "EduPartner AI"}}}
        return {"success": True}

    async def fake_exec_sql(sql, params=(), fetch=True):
        exec_calls.append((sql, params))
        return []

    async def fake_ai_reply(**_k):
        yield {"type": "text", "content": "Automate hostel, fee collection, and staff leaderboards for complete mental peace."}
        yield {"type": "done", "model_used": "Gemini/gemini-2.5-flash"}

    monkeypatch.setattr(lc, "call_sp", fake_call_sp)
    monkeypatch.setattr(lc, "exec_sql", fake_exec_sql)
    monkeypatch.setattr(lc, "_write_lc_audit_log", lambda *a, **k: asyncio.sleep(0))
    monkeypatch.setattr(lc, "_build_edu_public_portal_facts", lambda i, p: asyncio.sleep(0, result=("partner" if (p and not i) else "institute", "Portal facts", p)))
    monkeypatch.setattr(lc, "process_public_support_message", fake_ai_reply)

    current_actor = {"user": None}
    app.dependency_overrides[get_current_user] = lambda: current_actor["user"]
    try:
        client = TestClient(app)

        # 1. Partner owner sees partner-scoped KB & bulk SQL strictly enforces institute_id IS NULL AND partner_id = %s
        current_actor["user"] = {
            "id": "u-partner-1",
            "is_platform_user": True,
            "partner_id": "22222222-2222-2222-2222-222222222222",
            "is_root_platform_owner": False,
            "permissions": [
                "platform.live_chat.crud.read",
                "platform.live_chat.crud.create",
                "platform.live_chat.crud.update",
                "platform.live_chat.crud.delete",
                "live_chat.view",
                "live_chat.manage_kb",
            ],
        }
        rl_p = client.get("/api/live-chat/admin/knowledge-base")
        assert rl_p.status_code == 200
        assert rl_p.json()["portal_scope"] == "partner"
        assert rl_p.json()["data"][0]["portal_scope"] == "partner"

        rs_p = client.post("/api/live-chat/admin/knowledge-base/seed-recommended")
        assert rs_p.status_code == 200
        assert rs_p.json()["portal_scope"] == "partner"

        rb_p = client.post("/api/live-chat/admin/knowledge-base/bulk-action", json={"ids": ["kb-p1"], "action": "make_private"})
        assert rb_p.status_code == 200
        assert rb_p.json()["updated"] == 1
        assert any("institute_id IS NULL AND partner_id =" in sql and "is_public = FALSE" in sql for sql, _ in exec_calls)

        rt_p = client.post("/api/live-chat/admin/knowledge-base/test-retrieval", json={"query": "hostel and leaderboard", "simulate_ai": True})
        assert rt_p.status_code == 200
        assert rt_p.json()["portal_scope"] == "partner"
        assert "mental peace" in (rt_p.json()["ai_preview"] or "").lower()

        # 2. Institute admin sees ONLY institute-scoped KB & bulk SQL enforces institute_id = %s
        current_actor["user"] = {
            "id": "u-inst-1",
            "is_system_root": True,
            "institute_id": "44444444-4444-4444-4444-444444444444",
        }
        rl_i = client.get("/api/live-chat/admin/knowledge-base")
        assert rl_i.status_code == 200
        assert rl_i.json()["portal_scope"] == "institute"
        assert rl_i.json()["data"][0]["portal_scope"] == "institute"

        # 3. Conversation detail & visitors listing pass tenant isolation params
        async def fake_detail_and_visitors_sp(name, casts="", params=()):
            sp_calls.append((name, params))
            if name == "fn_lc_admin_get_detail":
                return {
                    "success": True,
                    "conversation": {"id": params[0], "reference_number": "CHT-2026-004399", "status": "Open"},
                    "visitor": {"id": "vis-1", "full_name": "king", "source_page": "/"},
                    "messages": [{"id": "m-1", "sender_type": "VISITOR", "sender_name": "king", "body_text": "Hi"}],
                    "previous_conversations": [],
                    "related_enquiries": [],
                }
            if name == "fn_lc_admin_list_visitors":
                return [{"id": "vis-1", "partner_id": params[3], "institute_id": params[0]}]
            if name == "fn_lc_start_or_resume_conversation":
                return {
                    "success": True,
                    "session_token": "tok-fresh-1",
                    "visitor": {"id": "vis-1", "full_name": "king"},
                    "conversation": {"id": "conv-99", "reference_number": "CHT-2026-009999", "status": "Open"},
                    "messages": [],
                }
            return {"success": True}

        monkeypatch.setattr(lc, "call_sp", fake_detail_and_visitors_sp)
        rd = client.get("/api/live-chat/admin/conversations/11111111-1111-1111-1111-111111111111")
        assert rd.status_code == 200
        assert rd.json()["visitor"]["full_name"] == "king"

        current_actor["user"] = {
            "id": "u-partner-2",
            "is_platform_user": True,
            "partner_id": "22222222-2222-2222-2222-222222222222",
            "is_root_platform_owner": False,
            "role": "partner_owner",
            "permissions": ["platform.live_chat.crud.read", "live_chat.view"],
        }
        rv = client.get("/api/live-chat/admin/visitors")
        assert rv.status_code == 200
        assert sp_calls[-1] == (
            "fn_lc_admin_list_visitors",
            (None, "last_seen_at", "DESC", "22222222-2222-2222-2222-222222222222"),
        )

        # 4. Public conversation start forwards partner_id cleanly
        rp = client.post(
            "/api/live-chat/public/conversations",
            json={
                "partner_id": "22222222-2222-2222-2222-222222222222",
                "full_name": "king",
                "mobile_number": "9876543210",
            },
        )
        assert rp.status_code == 200
        assert rp.json()["conversation"]["id"] == "conv-99"
    finally:
        app.dependency_overrides.pop(get_current_user, None)


def test_ws_live_chat_actor_resolves_platform_partner_consistently(monkeypatch):
    from app.api import live_chat as lc

    async def fake_enrich(actor, raise_on_inactive=True):
        actor["id"] = "plat-staff-1"
        actor["role"] = "platform_sre"
        return actor

    async def fake_get_eff(uid, inst_id, role_name=None):
        return {
            "role_name": role_name,
            "is_system_root": False,
            "is_platform_user": True,
            "allowed_keys": ["platform.live_chat.crud.read"],
            "denied_keys": [],
        }

    monkeypatch.setattr("app.middleware.auth._enrich_user_profile_context", fake_enrich)
    monkeypatch.setattr("app.services.rbac_service.get_effective_permissions", fake_get_eff)

    actor = asyncio.run(
        lc._resolve_ws_live_chat_actor(
            {"sub": "plat-staff-1", "email": "sre@shamiit.com", "partner_id": "22222222-2222-2222-2222-222222222222"}
        )
    )
    assert actor is not None
    assert actor["partner_id"] == "22222222-2222-2222-2222-222222222222"
    assert actor.get("is_platform_user") is True
    assert "platform.live_chat.crud.read" in actor["permissions"]


