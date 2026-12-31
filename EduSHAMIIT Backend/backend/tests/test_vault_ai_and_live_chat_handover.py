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
