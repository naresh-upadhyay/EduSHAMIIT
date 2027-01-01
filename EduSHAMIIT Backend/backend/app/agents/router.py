"""
Task Router - Dynamic multi-provider orchestration with Supabase Vault integration.
Enforces intelligent routing:
  1. Groq (Primary)
  2. Google Gemini
  3. xAI Grok
  4. OpenAI
  5. Cloudflare Workers AI
  6. OpenRouter
Prioritizes Tenant/Partner & Individual user credentials over Global credentials from Vault.
"""
import os
from typing import List, Dict, Any, Optional

IOT_KEYWORDS = [
    "fan", "light", "lights", "camera", "turn on", "turn off",
    "switch", "projector", "ac", "bulb", "switch off", "band karo",
    "on karo", "off karo", "chalao", "bund karo"
]

TOOL_KEYWORDS = [
    "fee", "fees", "attendance", "marks", "result", "schedule",
    "timetable", "leave", "salary", "payment", "dues", "absent",
    "homework", "exam", "library", "bus", "transport", "notice"
]


class TaskType:
    QA = "qa"
    GENERATION = "generation"
    TOOL_CALL = "tool_call"
    IOT_CONTROL = "iot_control"
    VISION = "vision"
    RAG = "rag"


def detect_task(message: str, has_image: bool = False) -> str:
    """Detect the type of task from user message."""
    if has_image:
        return TaskType.VISION

    msg = message.lower()

    if any(k in msg for k in ["pdf", "excel", "xlsx", "csv", "document", "spreadsheet", "report", "image", "picture", "illustration", "draw"]):
        return TaskType.TOOL_CALL

    if any(k in msg for k in IOT_KEYWORDS):
        return TaskType.IOT_CONTROL

    if any(k in msg for k in TOOL_KEYWORDS):
        return TaskType.TOOL_CALL

    if any(k in msg for k in ["explain", "solve", "what is", "how does", "help me", "define"]):
        return TaskType.RAG

    return TaskType.QA


def get_smart_secret(
    secret_name: str,
    user_id: Optional[str] = None,
    resolved_secrets: Optional[Dict[str, str]] = None,
) -> str:
    """
    Retrieve a secret value with smart priority:
    1. Explicit tenant/partner-scoped resolved_secrets map (if provided).
    2. If user_id is provided, Individual secret -> Global secret in Supabase Vault.
    3. Fallback to os.environ / settings / defaults.
    """
    if resolved_secrets:
        upper = secret_name.upper()
        for k in (secret_name, upper):
            if k in resolved_secrets and str(resolved_secrets[k]).strip():
                return str(resolved_secrets[k]).strip().strip("'\"")

    try:
        from app.services.supabase_client import get_supabase
        sb = get_supabase()
        params = {"p_secret_name": secret_name}
        if user_id:
            params["p_user_id"] = str(user_id)
        res = sb.rpc("get_smart_secret_value", params).execute()
        if res.data:
            val = res.data[0] if isinstance(res.data, list) else res.data
            if val is not None and str(val).strip():
                return str(val).strip().strip("'\"")
    except Exception:
        pass

    env_val = os.getenv(secret_name, "").strip().strip("'\"")
    if env_val:
        return env_val

    try:
        from app.config import settings
        cfg_val = getattr(settings, secret_name, None)
        if cfg_val and str(cfg_val).strip():
            return str(cfg_val).strip().strip("'\"")
    except Exception:
        pass

    if os.environ.get("TESTING") != "1" and not resolved_secrets:
        try:
            from app.services.supabase_client import resolve_runtime_ai_vault_secrets_sync
            vault_map = resolve_runtime_ai_vault_secrets_sync(user_id=user_id)
            upper = secret_name.upper()
            for k in (secret_name, upper):
                if k in vault_map and str(vault_map[k]).strip():
                    return str(vault_map[k]).strip().strip("'\"")
        except Exception:
            pass

    return ""


# =========================================================================
# Provider Keys & Models
# =========================================================================

_COMMON_PLACEHOLDERS = (
    "placeholder",
    "your-",
    "your_",
    "changeme",
    "example",
    "replace",
    "dummy",
)


def _is_real_key(key: str, placeholders: tuple = ()) -> bool:
    k = (key or "").strip().strip("'\"")
    if not k or len(k) < 8:
        return False
    kl = k.lower()
    if kl in {"none", "null", "undefined", "false", "true"}:
        return False
    return not any(p in kl for p in (_COMMON_PLACEHOLDERS + placeholders))


def get_grok_key(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve xAI Grok API key (XAI_API_KEY / GROK_API_KEY)."""
    key = (
        get_smart_secret("XAI_API_KEY", user_id, resolved_secrets)
        or get_smart_secret("GROK_API_KEY", user_id, resolved_secrets)
    )
    return key if _is_real_key(key, ("xai-placeholder", "grok-placeholder")) else ""


def is_grok_key_valid(key: str) -> bool:
    return _is_real_key(key, ("xai-placeholder", "grok-placeholder"))


def get_grok_models(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> List[str]:
    model_str = get_smart_secret("GROK_MODEL", user_id, resolved_secrets)
    if model_str:
        models = [m.strip() for m in model_str.split(",") if m.strip()]
        if models:
            return models
    return ["grok-3-mini", "grok-2-latest"]


def get_openai_key(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    key = get_smart_secret("OPENAI_API_KEY", user_id, resolved_secrets)
    return key if _is_real_key(key, ("sk-placeholder",)) else ""


def is_openai_key_valid(key: str) -> bool:
    return _is_real_key(key, ("sk-placeholder",))


def get_groq_key(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve Groq API key (Individual -> Global -> env)."""
    for candidate in (
        get_smart_secret("GROQ_API_KEY", user_id, resolved_secrets),
        os.getenv("GROQ_API_KEY", ""),
    ):
        if _is_real_key(candidate, ("gsk-placeholder", "gsk_placeholder")):
            return candidate
    return ""


def is_groq_key_valid(key: str) -> bool:
    return _is_real_key(key, ("gsk-placeholder", "gsk_placeholder"))


def get_groq_models(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> List[str]:
    """Retrieve Groq models list."""
    models_str = get_smart_secret("GROQ_MODELS", user_id, resolved_secrets)
    if models_str:
        models = [m.strip() for m in models_str.split(",") if m.strip()]
        if models:
            return models
    return ["qwen/qwen3.8-27b", "openai/gpt-oss-120b", "allam-2-7b"]


def get_gemini_key(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve Gemini key from Vault (Individual -> Global -> env)."""
    for candidate in (
        get_smart_secret("GEMINI_API_KEY", user_id, resolved_secrets),
        get_smart_secret("GOOGLE_API_KEY", user_id, resolved_secrets),
        os.getenv("GEMINI_API_KEY", ""),
        os.getenv("GOOGLE_API_KEY", ""),
    ):
        if _is_real_key(candidate, ("aiza-placeholder",)):
            return candidate
    return ""


def is_gemini_key_valid(key: str) -> bool:
    """Check if Gemini key is present and valid."""
    return _is_real_key(key, ("aiza-placeholder",))


def get_cloudflare_key(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve Cloudflare Workers AI token."""
    for candidate in (
        get_smart_secret("CLOUDFLARE_API_KEY", user_id, resolved_secrets),
        os.getenv("CLOUDFLARE_API_KEY", ""),
    ):
        if _is_real_key(candidate, ("cfut-placeholder",)):
            return candidate
    return ""


def get_cloudflare_account_id(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve Cloudflare Account ID."""
    acc_id = get_smart_secret("CLOUDFLARE_ACCOUNT_ID", user_id, resolved_secrets)
    if acc_id:
        return acc_id
    return os.getenv("CLOUDFLARE_ACCOUNT_ID", "")


def get_cloudflare_model(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve Cloudflare Workers AI model."""
    model = get_smart_secret("CLOUDFLARE_MODEL", user_id, resolved_secrets)
    if model:
        return model
    return "@cf/zai-org/glm-4.7-flash"


def get_openrouter_key(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> str:
    """Retrieve OpenRouter key from Vault, environ, or configured fallback."""
    for candidate in (
        get_smart_secret("OPENROUTER_API_KEY", user_id, resolved_secrets),
        os.getenv("OPENROUTER_API_KEY", ""),
    ):
        if _is_real_key(candidate, ("sk-or-v1-placeholder",)):
            return candidate
    return ""


def is_openrouter_key_valid(key: str) -> bool:
    return _is_real_key(key, ("sk-or-v1-placeholder",))


def get_openrouter_models(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> List[str]:
    """Retrieve OpenRouter free fallback models."""
    models_str = get_smart_secret("OPENROUTER_FALLBACK_MODELS", user_id, resolved_secrets)
    if models_str:
        models = [m.strip() for m in models_str.split(",") if m.strip()]
        if models:
            return models
    return [
        "nvidia/nemotron-3.5-lightning:free",
        "nvidia/nemotron-3-ultra-550b-a55b:free",
        "cohere/north-mini-code:free"
    ]


def get_provider_priority(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> List[str]:
    """Retrieve provider priority order (default: groq, gemini, grok, openai, cloudflare, openrouter)."""
    p_str = get_smart_secret("AI_PROVIDER_PRIORITY", user_id, resolved_secrets)
    if p_str:
        order = [p.strip().lower() for p in p_str.split(",") if p.strip()]
        if order:
            return order
    return ["groq", "gemini", "grok", "openai", "cloudflare", "openrouter"]


# =========================================================================
# LLM Constructors
# =========================================================================

def get_grok_llm(model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """Return an xAI Grok ChatOpenAI instance using Vault API key."""
    from langchain_openai import ChatOpenAI
    key = get_grok_key(user_id, resolved_secrets)
    models = get_grok_models(user_id, resolved_secrets)
    selected_model = model or (models[0] if models else "grok-3-mini")
    return ChatOpenAI(
        model=selected_model,
        api_key=key,
        base_url="https://api.x.ai/v1",
        temperature=0.3,
        max_tokens=8192,
        streaming=True,
    )


def get_openai_llm(model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """Return an OpenAI ChatOpenAI instance using Vault API key."""
    from langchain_openai import ChatOpenAI
    key = get_openai_key(user_id, resolved_secrets)
    selected_model = model or "gpt-4o-mini"
    return ChatOpenAI(
        model=selected_model,
        api_key=key,
        temperature=0.3,
        max_tokens=8192,
        streaming=True,
    )


def get_groq_llm(model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """Return a Groq ChatOpenAI instance using Vault API key."""
    from langchain_openai import ChatOpenAI
    key = get_groq_key(user_id, resolved_secrets)
    models = get_groq_models(user_id, resolved_secrets)
    selected_model = model or (models[0] if models else "qwen/qwen3.8-27b")
    return ChatOpenAI(
        model=selected_model,
        api_key=key,
        base_url="https://api.groq.com/openai/v1",
        temperature=0.3,
        max_tokens=8192,
        streaming=True,
        default_headers={
            "User-Agent": "curl/7.68.0",
            "HTTP-Referer": _get_llm_referer(),
            "X-Title": "EduSHAMIIT AI"
        }
    )


def get_gemini_llm(model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """Return a Gemini ChatGoogleGenerativeAI instance."""
    cert_flag = (os.environ.get("GOOGLE_API_USE_CLIENT_CERTIFICATE") or "").strip().lower()
    if cert_flag not in ("true", "false"):
        os.environ["GOOGLE_API_USE_CLIENT_CERTIFICATE"] = "false"
    from langchain_google_genai import ChatGoogleGenerativeAI
    key = get_gemini_key(user_id, resolved_secrets)
    selected_model = (model or get_smart_secret("GEMINI_MODEL", user_id, resolved_secrets) or "gemini-2.5-flash").strip()
    if "1.5" in selected_model or "3.5" in selected_model:
        selected_model = "gemini-2.5-flash"
    return ChatGoogleGenerativeAI(
        model=selected_model,
        temperature=0.3,
        max_tokens=8192,
        max_retries=1,
        streaming=True,
        google_api_key=key
    )


def get_cloudflare_llm(model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """Return a Cloudflare Workers AI ChatOpenAI instance."""
    from langchain_openai import ChatOpenAI
    key = get_cloudflare_key(user_id, resolved_secrets)
    acc_id = get_cloudflare_account_id(user_id, resolved_secrets)
    selected_model = model or get_cloudflare_model(user_id, resolved_secrets)
    return ChatOpenAI(
        model=selected_model,
        api_key=key,
        base_url=f"https://api.cloudflare.com/client/v4/accounts/{acc_id}/ai/v1",
        temperature=0.3,
        max_tokens=8192,
        streaming=True,
        default_headers={
            "User-Agent": "curl/7.68.0"
        }
    )


def get_openrouter_llm(model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """Return an OpenRouter ChatOpenAI instance using Vault API key."""
    from langchain_openai import ChatOpenAI
    openrouter_key = get_openrouter_key(user_id, resolved_secrets)
    models = get_openrouter_models(user_id, resolved_secrets)
    selected_model = model or (models[0] if models else "nvidia/nemotron-3.5-lightning:free")
    return ChatOpenAI(
        model=selected_model,
        api_key=openrouter_key,
        base_url="https://openrouter.ai/api/v1",
        temperature=0.3,
        max_tokens=8192,
        streaming=True,
        default_headers={
            "HTTP-Referer": _get_llm_referer(),
            "X-Title": "EduSHAMIIT AI"
        }
    )


# =========================================================================
# Candidate Chain & Orchestrator
# =========================================================================

from app.middleware.auth import get_public_base_url


def _get_llm_referer() -> str:
    return get_public_base_url() or ""


def get_candidate_chain(
    user_id: Optional[str] = None,
    preferred_model: Optional[str] = None,
    force_openrouter: bool = False,
    resolved_secrets: Optional[Dict[str, str]] = None,
    partner_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    """
    Construct the sequential multi-provider candidate chain using configured keys only:
    Groq, Gemini, xAI Grok, OpenAI, Cloudflare Workers AI, OpenRouter.
    """
    if os.environ.get("TESTING") != "1":
        try:
            from app.services.supabase_client import resolve_runtime_ai_vault_secrets_sync
            runtime_vault = resolve_runtime_ai_vault_secrets_sync(user_id=user_id, partner_id=partner_id)
            if runtime_vault:
                merged = dict(runtime_vault)
                if resolved_secrets:
                    merged.update({k: v for k, v in resolved_secrets.items() if v is not None and str(v).strip()})
                resolved_secrets = merged
        except Exception:
            pass
    candidates = []

    if preferred_model:
        pref_lower = preferred_model.lower()
        if "antigravity" in pref_lower:
            # Antigravity CLI delegates to the highest-priority configured Gemini / fast agent model
            if is_gemini_key_valid(get_gemini_key(user_id, resolved_secrets)):
                try:
                    candidates.append({"provider": "Antigravity CLI", "model": "gemini-2.5-flash", "llm": get_gemini_llm("gemini-2.5-flash", user_id, resolved_secrets)})
                except Exception:
                    pass
        elif "grok" in pref_lower or "xai" in pref_lower:
            if is_grok_key_valid(get_grok_key(user_id, resolved_secrets)):
                try:
                    candidates.append({"provider": "Grok", "model": preferred_model, "llm": get_grok_llm(preferred_model, user_id, resolved_secrets)})
                except Exception:
                    pass
        elif "gpt-" in pref_lower and "gpt-oss" not in pref_lower:
            if is_openai_key_valid(get_openai_key(user_id, resolved_secrets)):
                try:
                    candidates.append({"provider": "OpenAI", "model": preferred_model, "llm": get_openai_llm(preferred_model, user_id, resolved_secrets)})
                except Exception:
                    pass
        elif any(g in pref_lower for g in ["qwen", "groq", "gpt-oss", "allam"]):
            if is_groq_key_valid(get_groq_key(user_id, resolved_secrets)):
                try:
                    candidates.append({"provider": "Groq", "model": preferred_model, "llm": get_groq_llm(preferred_model, user_id, resolved_secrets)})
                except Exception:
                    pass
        elif "gemini" in pref_lower:
            if is_gemini_key_valid(get_gemini_key(user_id, resolved_secrets)):
                try:
                    candidates.append({"provider": "Gemini", "model": preferred_model, "llm": get_gemini_llm(preferred_model, user_id, resolved_secrets)})
                except Exception:
                    pass
        elif any(c in pref_lower for c in ["cloudflare", "glm", "@cf"]):
            if _is_real_key(get_cloudflare_key(user_id, resolved_secrets)) and get_cloudflare_account_id(user_id, resolved_secrets):
                try:
                    candidates.append({"provider": "Cloudflare", "model": preferred_model, "llm": get_cloudflare_llm(preferred_model, user_id, resolved_secrets)})
                except Exception:
                    pass
        elif any(o in pref_lower for o in ["nemotron", "cohere", "openrouter", "deepseek"]):
            if is_openrouter_key_valid(get_openrouter_key(user_id, resolved_secrets)):
                try:
                    candidates.append({"provider": "OpenRouter", "model": preferred_model, "llm": get_openrouter_llm(preferred_model, user_id, resolved_secrets)})
                except Exception:
                    pass

    if force_openrouter and is_openrouter_key_valid(get_openrouter_key(user_id, resolved_secrets)):
        for m in get_openrouter_models(user_id, resolved_secrets):
            try:
                candidates.append({"provider": "OpenRouter", "model": m, "llm": get_openrouter_llm(m, user_id, resolved_secrets)})
            except Exception:
                pass
        return candidates

    priority_order = get_provider_priority(user_id, resolved_secrets)

    for prov in priority_order:
        if prov in ("grok", "xai"):
            if is_grok_key_valid(get_grok_key(user_id, resolved_secrets)):
                for m in get_grok_models(user_id, resolved_secrets):
                    if not any(c["model"] == m for c in candidates):
                        try:
                            candidates.append({"provider": "Grok", "model": m, "llm": get_grok_llm(m, user_id, resolved_secrets)})
                        except Exception as e:
                            print(f"[Router] Error preparing Grok model {m}: {e}")

        elif prov == "openai":
            if is_openai_key_valid(get_openai_key(user_id, resolved_secrets)):
                for m in ["gpt-4o-mini", "gpt-4o"]:
                    if not any(c["model"] == m for c in candidates):
                        try:
                            candidates.append({"provider": "OpenAI", "model": m, "llm": get_openai_llm(m, user_id, resolved_secrets)})
                        except Exception as e:
                            print(f"[Router] Error preparing OpenAI model {m}: {e}")

        elif prov == "groq":
            if is_groq_key_valid(get_groq_key(user_id, resolved_secrets)):
                for m in get_groq_models(user_id, resolved_secrets):
                    if not any(c["model"] == m for c in candidates):
                        try:
                            candidates.append({"provider": "Groq", "model": m, "llm": get_groq_llm(m, user_id, resolved_secrets)})
                        except Exception as e:
                            print(f"[Router] Error preparing Groq model {m}: {e}")

        elif prov == "gemini":
            if is_gemini_key_valid(get_gemini_key(user_id, resolved_secrets)):
                gem_primary = (get_smart_secret("GEMINI_MODEL", user_id, resolved_secrets) or "gemini-2.5-flash").strip()
                if "1.5" in gem_primary:
                    gem_primary = "gemini-2.5-flash"
                for m in [gem_primary, "gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.0-flash"]:
                    if not any(c["model"] == m for c in candidates):
                        try:
                            candidates.append({"provider": "Gemini", "model": m, "llm": get_gemini_llm(m, user_id, resolved_secrets)})
                        except Exception as e:
                            print(f"[Router] Error preparing Gemini model {m}: {e}")

        elif prov in ("cloudflare", "cloudflare_ai", "cf"):
            if _is_real_key(get_cloudflare_key(user_id, resolved_secrets)) and get_cloudflare_account_id(user_id, resolved_secrets):
                cf_m = get_cloudflare_model(user_id, resolved_secrets)
                if not any(c["model"] == cf_m for c in candidates):
                    try:
                        candidates.append({"provider": "Cloudflare", "model": cf_m, "llm": get_cloudflare_llm(cf_m, user_id, resolved_secrets)})
                    except Exception as e:
                        print(f"[Router] Error preparing Cloudflare model {cf_m}: {e}")

        elif prov == "openrouter":
            if is_openrouter_key_valid(get_openrouter_key(user_id, resolved_secrets)):
                for m in get_openrouter_models(user_id, resolved_secrets):
                    if not any(c["model"] == m for c in candidates):
                        try:
                            candidates.append({"provider": "OpenRouter", "model": m, "llm": get_openrouter_llm(m, user_id, resolved_secrets)})
                        except Exception as e:
                            print(f"[Router] Error preparing OpenRouter model {m}: {e}")

    return candidates


def get_llm(task: str = "qa", force_openrouter: bool = False, preferred_model: Optional[str] = None, user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None):
    """
    Return the primary LLM for this task with dynamic multi-provider resolution.
    """
    candidates = get_candidate_chain(user_id=user_id, preferred_model=preferred_model, force_openrouter=force_openrouter, resolved_secrets=resolved_secrets)
    if candidates:
        return candidates[0]["llm"]
    return get_openrouter_llm("nvidia/nemotron-3.5-lightning:free", user_id, resolved_secrets)


def list_available_ai_models(
    user_id: Optional[str] = None,
    resolved_secrets: Optional[Dict[str, str]] = None,
    partner_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    """
    Return dynamic AI models backed by configured Vault / runtime API keys plus Antigravity CLI.
    """
    if os.environ.get("TESTING") != "1":
        try:
            from app.services.supabase_client import resolve_runtime_ai_vault_secrets_sync
            runtime_vault = resolve_runtime_ai_vault_secrets_sync(user_id=user_id, partner_id=partner_id)
            if runtime_vault:
                merged = dict(runtime_vault)
                if resolved_secrets:
                    merged.update({k: v for k, v in resolved_secrets.items() if v is not None and str(v).strip()})
                resolved_secrets = merged
        except Exception:
            pass

    models: List[Dict[str, Any]] = [
        {
            "provider_name": "Antigravity CLI",
            "model_name": "antigravity-cli",
            "display_name": "Antigravity CLI (Agentic Fast Router)",
            "vault_configured": True,
            "is_default": True,
        }
    ]

    if is_gemini_key_valid(get_gemini_key(user_id, resolved_secrets)):
        for m, label in (
            ("gemini-2.5-flash", "Gemini 2.5 Flash (Vault API Key)"),
            ("gemini-2.5-flash-lite", "Gemini 2.5 Flash Lite (Vault API Key)"),
            ("gemini-2.0-flash", "Gemini 2.0 Flash (Vault API Key)"),
        ):
            models.append({
                "provider_name": "Google Gemini",
                "model_name": m,
                "display_name": label,
                "vault_configured": True,
                "is_default": False,
            })

    if is_groq_key_valid(get_groq_key(user_id, resolved_secrets)):
        for m in get_groq_models(user_id, resolved_secrets):
            models.append({
                "provider_name": "Groq",
                "model_name": m,
                "display_name": f"Groq • {m} (Vault API Key)",
                "vault_configured": True,
                "is_default": False,
            })

    if is_openai_key_valid(get_openai_key(user_id, resolved_secrets)):
        for m, label in (
            ("gpt-4o-mini", "OpenAI GPT-4o Mini (Vault API Key)"),
            ("gpt-4o", "OpenAI GPT-4o (Vault API Key)"),
        ):
            models.append({
                "provider_name": "OpenAI",
                "model_name": m,
                "display_name": label,
                "vault_configured": True,
                "is_default": False,
            })

    if is_grok_key_valid(get_grok_key(user_id, resolved_secrets)):
        for m in get_grok_models(user_id, resolved_secrets):
            models.append({
                "provider_name": "xAI Grok",
                "model_name": m,
                "display_name": f"xAI • {m} (Vault API Key)",
                "vault_configured": True,
                "is_default": False,
            })

    if _is_real_key(get_cloudflare_key(user_id, resolved_secrets)) and get_cloudflare_account_id(user_id, resolved_secrets):
        cf_m = get_cloudflare_model(user_id, resolved_secrets)
        models.append({
            "provider_name": "Cloudflare Workers AI",
            "model_name": cf_m,
            "display_name": f"Cloudflare • {cf_m} (Vault API Key)",
            "vault_configured": True,
            "is_default": False,
        })

    if is_openrouter_key_valid(get_openrouter_key(user_id, resolved_secrets)):
        for m in get_openrouter_models(user_id, resolved_secrets):
            models.append({
                "provider_name": "OpenRouter",
                "model_name": m,
                "display_name": f"OpenRouter • {m} (Vault API Key)",
                "vault_configured": True,
                "is_default": False,
            })

    return models


def get_fallback_llms(user_id: Optional[str] = None, resolved_secrets: Optional[Dict[str, str]] = None) -> List[Any]:
    """Return list of fallback LLMs excluding the primary candidate."""
    candidates = get_candidate_chain(user_id=user_id, resolved_secrets=resolved_secrets)
    if len(candidates) > 1:
        return [c["llm"] for c in candidates[1:]]
    return []
