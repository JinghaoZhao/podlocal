"""Persistent user AI provider & bilingual language settings store (100% stdlib).

Stores user settings in `~/.podlocal/config.json` (permissions `0o600`), with
`PODLOCAL_CONFIG_PATH` override for tests or containerized deployments.
API keys are NEVER returned in plaintext by `get_public_config()`.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import time
from typing import Any, Callable, Dict, List, Optional
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

CONFIG_PATH_ENV = "PODLOCAL_CONFIG_PATH"
DEFAULT_CONFIG_PATH = Path.home() / ".podlocal" / "config.json"

SUPPORTED_TARGET_LANGUAGES: List[Dict[str, str]] = [
    {"code": "none", "label": "None (Monolingual)", "native_label": "Original Only", "english_name": "None"},
    {"code": "zh", "label": "中文 (Chinese)", "native_label": "中文", "english_name": "Simplified Chinese"},
    {"code": "en", "label": "English", "native_label": "English", "english_name": "English"},
    {"code": "ja", "label": "日本語 (Japanese)", "native_label": "日本語", "english_name": "Japanese"},
    {"code": "ko", "label": "한국어 (Korean)", "native_label": "한국어", "english_name": "Korean"},
    {"code": "es", "label": "Español (Spanish)", "native_label": "Español", "english_name": "Spanish"},
    {"code": "fr", "label": "Français (French)", "native_label": "Français", "english_name": "French"},
    {"code": "de", "label": "Deutsch (German)", "native_label": "Deutsch", "english_name": "German"},
    {"code": "pt", "label": "Português (Portuguese)", "native_label": "Português", "english_name": "Portuguese"},
]

TARGET_LANGUAGE_MAP: Dict[str, Dict[str, str]] = {
    item["code"]: item for item in SUPPORTED_TARGET_LANGUAGES
}
SUPPORTED_TARGET_LANGUAGE_CODES = tuple(TARGET_LANGUAGE_MAP.keys())

PROVIDER_PRESETS: List[Dict[str, Any]] = [
    {
        "id": "ollama",
        "name": "Ollama (Local)",
        "api_style": "openai",
        "default_base_url": "http://localhost:11434/v1",
        "default_model": "qwen3:8b",
        "suggested_models": [
            "qwen3:8b",
            "gemma4:12b",
            "gemma4:26b",
            "qwen3:32b",
            "deepseek-r1:8b",
            "llama4:scout",
        ],
        "requires_api_key": False,
        "env_var": "OLLAMA_API_KEY",
        "badge": "100% Free Local",
        "setup_hint": "ollama pull qwen3:8b",
        "key_url": "https://ollama.com/download",
        "docs_url": "https://ollama.com/library",
        "description": "100% free & private offline synthesis on your own machine.",
    },
    {
        "id": "gemini",
        "name": "Google Gemini",
        "api_style": "openai",
        "default_base_url": "https://generativelanguage.googleapis.com/v1beta/openai",
        "default_model": "gemini-3.8-flash",
        "suggested_models": [
            "gemini-3.8-flash",
            "gemini-3.5-flash-lite",
            "gemini-4-neon",
            "gemini-4-hydrogen",
            "gemini-4-carbon",
        ],
        "requires_api_key": True,
        "env_var": "GEMINI_API_KEY",
        "badge": "Free Tier",
        "setup_hint": "Free API key at Google AI Studio — huge context window for long podcasts.",
        "key_url": "https://aistudio.google.com/apikey",
        "docs_url": "https://ai.google.dev/gemini-api/docs/models",
        "description": "Generous free tier with huge context window, ideal for 2+ hour episodes.",
    },
    {
        "id": "deepseek",
        "name": "DeepSeek",
        "api_style": "openai",
        "default_base_url": "https://api.deepseek.com/v1",
        "default_model": "deepseek-flash",
        "suggested_models": [
            "deepseek-flash",
            "deepseek-v4-pro",
            "deepseek-chat",
            "deepseek-reasoner",
        ],
        "requires_api_key": True,
        "env_var": "DEEPSEEK_API_KEY",
        "badge": "Low Cost / CN-Friendly",
        "setup_hint": "Fast, ultra-low-cost synthesis and bilingual translation.",
        "key_url": "https://platform.deepseek.com/api_keys",
        "docs_url": "https://api-docs.deepseek.com/",
        "description": "Ultra-low-cost high-quality synthesis; works directly in Mainland China.",
    },
    {
        "id": "openrouter",
        "name": "OpenRouter",
        "api_style": "openai",
        "default_base_url": "https://openrouter.ai/api/v1",
        "default_model": "google/gemini-3.8-flash",
        "suggested_models": [
            "google/gemini-3.8-flash",
            "google/gemma-4-31b-it:free",
            "deepseek/deepseek-v4.1-flash",
            "qwen/qwen3.8-flash",
            "anthropic/claude-sonnet-5.5",
            "openai/gpt-6.2-sol",
        ],
        "requires_api_key": True,
        "env_var": "OPENROUTER_API_KEY",
        "badge": "450+ Models",
        "setup_hint": "One key for 450+ models including free-tier endpoints.",
        "key_url": "https://openrouter.ai/keys",
        "docs_url": "https://openrouter.ai/models",
        "description": "Unified gateway to 450+ models with free-tier options.",
    },
    {
        "id": "siliconflow",
        "name": "SiliconFlow (硅基流动)",
        "api_style": "openai",
        "default_base_url": "https://api.siliconflow.cn/v1",
        "default_model": "deepseek-ai/DeepSeek-V4.1-Flash",
        "suggested_models": [
            "deepseek-ai/DeepSeek-V4.1-Flash",
            "deepseek-ai/DeepSeek-V4-Pro",
            "Qwen/Qwen3.8-27B",
            "Qwen/Qwen3-32B",
            "Qwen/Qwen3-8B",
        ],
        "requires_api_key": True,
        "env_var": "SILICONFLOW_API_KEY",
        "badge": "CN Free Tier",
        "setup_hint": "Fast CN-friendly DeepSeek V4 & Qwen3.8 endpoints with free tier.",
        "key_url": "https://cloud.siliconflow.cn/account/ak",
        "docs_url": "https://docs.siliconflow.cn/",
        "description": "CN-friendly API hosting DeepSeek V4.1 & Qwen3.8 models.",
    },
    {
        "id": "openai",
        "name": "OpenAI",
        "api_style": "openai",
        "default_base_url": "https://api.openai.com/v1",
        "default_model": "gpt-6.2-sol",
        "audio_model": "gpt-transcribe",
        "suggested_models": [
            "gpt-6.2-sol",
            "gpt-6.2-astra",
            "gpt-6.2-astra-pro",
            "gpt-6.1-terra",
            "gpt-6-luna",
        ],
        "requires_api_key": True,
        "env_var": "OPENAI_API_KEY",
        "badge": "Cloud",
        "setup_hint": "Official OpenAI API key.",
        "key_url": "https://platform.openai.com/api-keys",
        "docs_url": "https://platform.openai.com/docs/models",
        "description": "Fast structured JSON synthesis via OpenAI GPT-6.2.",
    },
    {
        "id": "anthropic",
        "name": "Anthropic Claude",
        "api_style": "anthropic",
        "default_base_url": "https://api.anthropic.com/v1",
        "default_model": "claude-sonnet-5-5",
        "suggested_models": [
            "claude-sonnet-5-5",
            "claude-haiku-5-5",
            "claude-opus-5-5",
            "claude-sonnet-4-6",
            "claude-opus-4-6",
        ],
        "requires_api_key": True,
        "env_var": "ANTHROPIC_API_KEY",
        "badge": "Top Quality",
        "setup_hint": "Official Anthropic Messages API key.",
        "key_url": "https://console.anthropic.com/settings/keys",
        "docs_url": "https://docs.anthropic.com/en/docs/about-claude/models",
        "description": "Best-in-class nuance for long-form editorial notes & translation.",
    },
    {
        "id": "groq",
        "name": "Groq",
        "api_style": "openai",
        "default_base_url": "https://api.groq.com/openai/v1",
        "default_model": "openai/gpt-oss-120b",
        "audio_model": "whisper-large-v3-turbo",
        "suggested_models": [
            "openai/gpt-oss-120b",
            "openai/gpt-oss-20b",
            "llama-3.3-70b-versatile",
            "llama-3.1-8b-instant",
        ],
        "requires_api_key": True,
        "env_var": "GROQ_API_KEY",
        "badge": "Ultra-Fast Free Tier",
        "setup_hint": "Blazing-fast LPU inference with a generous free developer tier.",
        "key_url": "https://console.groq.com/keys",
        "docs_url": "https://console.groq.com/docs/models",
        "description": "Ultra-fast open-weight inference with free developer rate limits.",
    },
    {
        "id": "together",
        "name": "Together AI",
        "api_style": "openai",
        "default_base_url": "https://api.together.xyz/v1",
        "default_model": "Qwen/Qwen3-32B",
        "suggested_models": [
            "Qwen/Qwen3-32B",
            "openai/gpt-oss-120b",
            "deepseek-ai/DeepSeek-V4.1-Flash",
            "meta-llama/Llama-3.3-70B-Instruct-Turbo",
        ],
        "requires_api_key": True,
        "env_var": "TOGETHER_API_KEY",
        "badge": "Open-Weight Cloud",
        "setup_hint": "Hosted open-weight Qwen, GPT-OSS & DeepSeek models at low cost.",
        "key_url": "https://api.together.xyz/settings/api-keys",
        "docs_url": "https://docs.together.ai/",
        "description": "High-throughput open-weight cloud endpoints for Qwen, GPT-OSS & DeepSeek.",
    },
    {
        "id": "mistral",
        "name": "Mistral AI",
        "api_style": "openai",
        "default_base_url": "https://api.mistral.ai/v1",
        "default_model": "mistral-large-latest",
        "suggested_models": [
            "mistral-large-latest",
            "mistral-medium-latest",
            "mistral-small-latest",
            "mistral-small-2603",
        ],
        "requires_api_key": True,
        "env_var": "MISTRAL_API_KEY",
        "badge": "EU / Open-Weight",
        "setup_hint": "European-hosted Mistral Large 4 / Small 4 models strong in EN/FR/DE/ES/PT.",
        "key_url": "https://console.mistral.ai/api-keys",
        "docs_url": "https://docs.mistral.ai/getting-started/models/",
        "description": "EU-hosted open & commercial models with strong European language quality.",
    },
    {
        "id": "xai",
        "name": "xAI Grok",
        "api_style": "openai",
        "default_base_url": "https://api.x.ai/v1",
        "default_model": "grok-4.7",
        "suggested_models": [
            "grok-4.7",
            "grok-4.6",
            "grok-4.1-fast",
            "grok-4.20-reasoning",
        ],
        "requires_api_key": True,
        "env_var": "XAI_API_KEY",
        "badge": "Grok",
        "setup_hint": "Official xAI OpenAI-compatible API endpoint.",
        "key_url": "https://console.x.ai",
        "docs_url": "https://docs.x.ai/docs/models",
        "description": "Fast synthesis via xAI Grok 4.7 models.",
    },
    {
        "id": "lmstudio",
        "name": "LM Studio (Local)",
        "api_style": "openai",
        "default_base_url": "http://localhost:1234/v1",
        "default_model": "local-model",
        "suggested_models": ["local-model"],
        "requires_api_key": False,
        "env_var": "",
        "badge": "Local GUI",
        "setup_hint": "Start LM Studio Local Server on http://localhost:1234/v1.",
        "key_url": "https://lmstudio.ai/",
        "docs_url": "https://lmstudio.ai/docs",
        "description": "Zero-key local GUI inference server via OpenAI-compatible API.",
    },
    {
        "id": "vllm",
        "name": "vLLM / MLX-LM / llama.cpp",
        "api_style": "openai",
        "default_base_url": "http://localhost:8000/v1",
        "default_model": "default",
        "suggested_models": ["default", "mlx-community/Qwen3-8B-4bit"],
        "requires_api_key": False,
        "env_var": "",
        "badge": "Self-Hosted Server",
        "setup_hint": "Point to your local vLLM, mlx_lm.server, or llama-server on port 8000.",
        "key_url": "https://docs.vllm.ai/",
        "docs_url": "https://docs.vllm.ai/en/latest/serving/openai_compatible_server.html",
        "description": "Self-hosted GPU/Apple Silicon OpenAI-compatible inference server.",
    },
    {
        "id": "custom",
        "name": "Custom OpenAI-Compatible",
        "api_style": "openai",
        "default_base_url": "",
        "default_model": "",
        "suggested_models": [],
        "requires_api_key": False,
        "env_var": "OPENAI_API_KEY",
        "badge": "Custom URL",
        "setup_hint": "Any vLLM, MLX-LM, OneAPI, or self-hosted OpenAI-compatible /v1 endpoint.",
        "key_url": "",
        "docs_url": "",
        "description": "Connect any OpenAI-compatible chat completions endpoint.",
    },
]

PROVIDER_PRESETS_BY_ID: Dict[str, Dict[str, Any]] = {
    p["id"]: p for p in PROVIDER_PRESETS
}


def get_config_path(config_path: Optional[Path | str] = None) -> Path:
    """Resolve config file path (`config_path` > `PODLOCAL_CONFIG_PATH` > `~/.podlocal/config.json`)."""
    if config_path is not None:
        return Path(config_path).expanduser()
    env_override = os.environ.get(CONFIG_PATH_ENV, "").strip()
    if env_override:
        return Path(env_override).expanduser()
    return DEFAULT_CONFIG_PATH


def normalize_target_language(code: Optional[str], *, default: str = "zh") -> str:
    """Normalize a target language code against `SUPPORTED_TARGET_LANGUAGES`."""
    if code is None:
        return default
    raw = str(code).strip().lower()
    if not raw:
        return default
    aliases = {
        "off": "none",
        "monolingual": "none",
        "single": "none",
        "zh-cn": "zh",
        "zh-tw": "zh",
        "chinese": "zh",
        "english": "en",
        "en-us": "en",
        "en-gb": "en",
        "japanese": "ja",
        "jp": "ja",
        "korean": "ko",
        "kr": "ko",
        "spanish": "es",
        "french": "fr",
        "german": "de",
        "portuguese": "pt",
        "pt-br": "pt",
    }
    norm = aliases.get(raw, raw)
    if norm not in TARGET_LANGUAGE_MAP:
        valid = ", ".join(SUPPORTED_TARGET_LANGUAGE_CODES)
        raise ValueError(f"Unsupported target language {code!r}. Supported: {valid}")
    return norm


def get_target_language_info(code: Optional[str]) -> Dict[str, str]:
    """Return metadata dict (`code`, `label`, `native_label`, `english_name`) for a language code."""
    try:
        norm = normalize_target_language(code, default="none")
    except ValueError:
        norm = "none"
    return dict(TARGET_LANGUAGE_MAP[norm])


def mask_api_key(api_key: Optional[str]) -> str:
    """Mask an API key for safe display (`sk-…abcd`), never exposing the full secret."""
    key = str(api_key or "").strip()
    if not key:
        return ""
    if len(key) <= 8:
        return "•" * len(key)
    prefix = key[:3]
    if "-" in key[:6]:
        dash_idx = key.find("-")
        prefix = key[: dash_idx + 1]
    return f"{prefix}…{key[-4:]}"


def _default_config_dict() -> Dict[str, Any]:
    return {
        "schema_version": "1.0",
        "llm": {
            "provider": "",
            "model": "",
            "base_url": "",
            "api_key": "",
        },
        "providers": {},
        "target_language": "zh",
    }


def load_config(config_path: Optional[Path | str] = None) -> Dict[str, Any]:
    """Load raw user settings from disk (including saved API keys for internal backend use)."""
    path = get_config_path(config_path)
    cfg = _default_config_dict()
    if not path.exists():
        return cfg
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return cfg
    if not isinstance(raw, dict):
        return cfg

    llm_raw = raw.get("llm") if isinstance(raw.get("llm"), dict) else {}
    cfg["llm"] = {
        "provider": str(llm_raw.get("provider") or "").strip().lower(),
        "model": str(llm_raw.get("model") or "").strip(),
        "base_url": str(llm_raw.get("base_url") or "").strip(),
        "api_key": str(llm_raw.get("api_key") or "").strip(),
    }

    providers_out: Dict[str, Dict[str, str]] = {}
    if isinstance(raw.get("providers"), dict):
        for pid, pdata in raw["providers"].items():
            if not isinstance(pdata, dict):
                continue
            key_id = str(pid).strip().lower()
            if key_id:
                providers_out[key_id] = {
                    "model": str(pdata.get("model") or "").strip(),
                    "base_url": str(pdata.get("base_url") or "").strip(),
                    "api_key": str(pdata.get("api_key") or "").strip(),
                }
    cfg["providers"] = providers_out

    try:
        cfg["target_language"] = normalize_target_language(raw.get("target_language"), default="zh")
    except ValueError:
        cfg["target_language"] = "zh"

    return cfg


def save_config(
    patch: Dict[str, Any],
    config_path: Optional[Path | str] = None,
) -> Dict[str, Any]:
    """Merge `patch` into persisted config (`chmod 0o600`) and return masked public config.

    Accepts either flat keys (`provider`, `model`, `base_url`, `api_key`, `clear_api_key`,
    `target_language`) or nested `llm: {...}` plus `target_language`.
    Omitting `api_key` preserves an existing saved key for that provider; pass
    `clear_api_key=True` to delete a stored key.
    """
    if not isinstance(patch, dict):
        raise ValueError("Config patch must be a JSON object.")

    cfg = load_config(config_path)
    llm_patch = patch.get("llm") if isinstance(patch.get("llm"), dict) else {}

    def _pick(key: str) -> Any:
        if key in llm_patch:
            return llm_patch[key]
        if key in patch:
            return patch[key]
        return None

    provider_val = _pick("provider")
    if provider_val is not None:
        prov = str(provider_val).strip().lower()
        if prov and prov not in PROVIDER_PRESETS_BY_ID:
            raise ValueError(
                f"Unknown provider {prov!r}. Supported: {', '.join(PROVIDER_PRESETS_BY_ID.keys())}"
            )
        cfg["llm"]["provider"] = prov
    active_prov = cfg["llm"]["provider"]

    prov_store: Dict[str, str] = {}
    if active_prov:
        prov_store = dict(cfg["providers"].get(active_prov) or {})

    preset = PROVIDER_PRESETS_BY_ID.get(active_prov) if active_prov else None

    model_val = _pick("model")
    if model_val is not None:
        cfg["llm"]["model"] = str(model_val).strip()
    elif provider_val is not None and active_prov:
        cfg["llm"]["model"] = prov_store.get("model") or (preset["default_model"] if preset else "")

    base_url_val = _pick("base_url")
    if base_url_val is not None:
        url_str = str(base_url_val).strip()
        if url_str and not url_str.startswith(("http://", "https://")):
            raise ValueError("base_url must start with http:// or https://")
        cfg["llm"]["base_url"] = url_str
    elif provider_val is not None and active_prov:
        cfg["llm"]["base_url"] = prov_store.get("base_url") or (preset["default_base_url"] if preset else "")

    clear_key = bool(patch.get("clear_api_key") or llm_patch.get("clear_api_key"))
    api_key_val = _pick("api_key")
    if clear_key:
        cfg["llm"]["api_key"] = ""
    elif api_key_val is not None and str(api_key_val).strip():
        cfg["llm"]["api_key"] = str(api_key_val).strip()
    elif provider_val is not None and active_prov:
        # Restore previously saved key for the newly selected provider
        cfg["llm"]["api_key"] = prov_store.get("api_key", "")

    if active_prov:
        cfg["providers"][active_prov] = {
            "model": cfg["llm"]["model"],
            "base_url": cfg["llm"]["base_url"],
            "api_key": cfg["llm"]["api_key"],
        }

    if "target_language" in patch and patch["target_language"] is not None:
        cfg["target_language"] = normalize_target_language(patch["target_language"])

    path = get_config_path(config_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(path.parent, 0o700)
    except OSError:
        pass

    tmp_path = path.with_suffix(".json.tmp")
    tmp_path.write_text(json.dumps(cfg, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    try:
        os.chmod(tmp_path, 0o600)
    except OSError:
        pass
    os.replace(tmp_path, path)
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass

    return get_public_config(config_path)


def get_public_config(config_path: Optional[Path | str] = None) -> Dict[str, Any]:
    """Return safe UI/API settings payload with API keys masked (`has_api_key` + `api_key_masked`)."""
    path = get_config_path(config_path)
    cfg = load_config(path)
    llm = cfg["llm"]
    active_key = llm.get("api_key") or ""

    providers_status: Dict[str, Dict[str, Any]] = {}
    for preset in PROVIDER_PRESETS:
        pid = preset["id"]
        saved = cfg["providers"].get(pid) or {}
        saved_key = saved.get("api_key") or ""
        env_var = preset.get("env_var") or ""
        env_key = os.environ.get(env_var, "").strip() if env_var else ""
        effective_key = saved_key or env_key
        providers_status[pid] = {
            "has_api_key": bool(effective_key),
            "api_key_source": "config" if saved_key else ("env" if env_key else "none"),
            "api_key_masked": mask_api_key(effective_key),
            "model": saved.get("model") or preset["default_model"],
            "base_url": saved.get("base_url") or preset["default_base_url"],
        }

    return {
        "schema_version": cfg.get("schema_version", "1.0"),
        "config_path": str(path),
        "llm": {
            "provider": llm.get("provider") or "",
            "model": llm.get("model") or "",
            "base_url": llm.get("base_url") or "",
            "has_api_key": bool(active_key),
            "api_key_masked": mask_api_key(active_key),
        },
        "providers_status": providers_status,
        "target_language": cfg.get("target_language") or "zh",
        "presets": PROVIDER_PRESETS,
        "target_languages": SUPPORTED_TARGET_LANGUAGES,
    }


def _endpoint_for_provider(api_style: str, base_url: str) -> str:
    base = base_url.strip().rstrip("/")
    if api_style == "anthropic":
        return base if base.endswith("/messages") else f"{base}/messages"
    if base.endswith("/chat/completions"):
        return base
    if base.endswith("/v1") or base.endswith("/openai") or "/v1/" in base:
        return f"{base}/chat/completions"
    return f"{base}/v1/chat/completions"


def resolve_saved_llm_config(
    config_path: Optional[Path | str] = None,
    *,
    timeout: int = 300,
) -> Optional[Dict[str, Any]]:
    """Return concrete LLM connection settings from `~/.podlocal/config.json`, or `None` if unset."""
    path = get_config_path(config_path)
    if not path.exists():
        return None
    cfg = load_config(path)
    llm = cfg["llm"]
    provider = (llm.get("provider") or "").strip().lower()
    if not provider:
        return None

    preset = PROVIDER_PRESETS_BY_ID.get(provider)
    api_style = preset["api_style"] if preset else "openai"
    base_url = (llm.get("base_url") or (preset["default_base_url"] if preset else "")).strip()
    model = (llm.get("model") or (preset["default_model"] if preset else "")).strip()
    api_key = (llm.get("api_key") or "").strip()

    if not api_key and preset and preset.get("env_var"):
        api_key = os.environ.get(preset["env_var"], "").strip()

    if not base_url:
        return None
    if preset and preset.get("requires_api_key") and not api_key:
        return None
    if not model and provider != "ollama":
        return None

    return {
        "provider": provider,
        "api_style": api_style,
        "model": model or "qwen3:8b",
        "base_url": _endpoint_for_provider(api_style, base_url),
        "raw_base_url": base_url,
        "api_key": api_key or None,
        "timeout": timeout,
    }


def test_llm_connection(
    provider: str,
    model: str = "",
    api_key: Optional[str] = None,
    base_url: str = "",
    *,
    config_path: Optional[Path | str] = None,
    timeout: int = 15,
    opener: Optional[Callable[..., Any]] = None,
) -> Dict[str, Any]:
    """Run a fast live connectivity & auth check against the selected LLM provider."""
    prov = str(provider or "").strip().lower()
    if prov not in PROVIDER_PRESETS_BY_ID:
        return {
            "ok": False,
            "provider": prov,
            "model": model,
            "latency_ms": 0,
            "message": f"Unknown provider {prov!r}.",
        }

    preset = PROVIDER_PRESETS_BY_ID[prov]
    cfg = load_config(config_path)
    saved_prov = cfg["providers"].get(prov) or {}

    eff_model = (model or saved_prov.get("model") or preset["default_model"]).strip()
    eff_base = (base_url or saved_prov.get("base_url") or preset["default_base_url"]).strip()
    eff_key = (api_key or "").strip()
    if not eff_key:
        eff_key = (saved_prov.get("api_key") or "").strip()
    if not eff_key and cfg["llm"].get("provider") == prov:
        eff_key = (cfg["llm"].get("api_key") or "").strip()
    if not eff_key and preset.get("env_var"):
        eff_key = os.environ.get(preset["env_var"], "").strip()

    if not eff_base or not eff_base.startswith(("http://", "https://")):
        return {
            "ok": False,
            "provider": prov,
            "model": eff_model,
            "latency_ms": 0,
            "message": "Base URL is required and must start with http:// or https://.",
        }

    if preset.get("requires_api_key") and not eff_key:
        return {
            "ok": False,
            "provider": prov,
            "model": eff_model,
            "latency_ms": 0,
            "message": f"API key is required for {preset['name']}.",
        }

    http_open = opener or urlopen
    t0 = time.perf_counter()

    # Fast local Ollama check via /api/tags
    if prov == "ollama":
        host_base = eff_base.rstrip("/")
        if host_base.endswith("/v1"):
            host_base = host_base[:-3]
        elif host_base.endswith("/v1/chat/completions"):
            host_base = host_base[: -len("/v1/chat/completions")]
        req = Request(f"{host_base}/api/tags", headers={"Accept": "application/json"}, method="GET")
        try:
            with http_open(req, timeout=timeout) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="replace"))
            latency_ms = int(round((time.perf_counter() - t0) * 1000))
            models = [str(m.get("name")) for m in (data.get("models") or []) if isinstance(m, dict) and m.get("name")]
            if not models:
                return {
                    "ok": True,
                    "provider": prov,
                    "model": eff_model,
                    "latency_ms": latency_ms,
                    "message": f"Connected to Ollama, but no models installed yet. Run `ollama pull {eff_model}`.",
                }
            if eff_model and not any(m == eff_model or m.startswith(f"{eff_model}:") for m in models):
                return {
                    "ok": True,
                    "provider": prov,
                    "model": eff_model,
                    "latency_ms": latency_ms,
                    "message": f"Connected to Ollama ({len(models)} models found; pull `{eff_model}` or pick from: {', '.join(models[:4])}).",
                }
            return {
                "ok": True,
                "provider": prov,
                "model": eff_model or models[0],
                "latency_ms": latency_ms,
                "message": f"Connected to Ollama — model `{eff_model or models[0]}` is ready.",
            }
        except (HTTPError, URLError, OSError, ValueError) as exc:
            latency_ms = int(round((time.perf_counter() - t0) * 1000))
            return {
                "ok": False,
                "provider": prov,
                "model": eff_model,
                "latency_ms": latency_ms,
                "message": f"Could not reach Ollama at {host_base}: {exc}. Start it with `ollama serve`.",
            }

    # Live minimal 1-token chat/messages probe for cloud or local OpenAI-compatible servers
    api_style = preset["api_style"]
    endpoint = _endpoint_for_provider(api_style, eff_base)
    headers: Dict[str, str] = {
        "Content-Type": "application/json",
        "Accept": "application/json",
    }
    if api_style == "anthropic":
        headers["x-api-key"] = eff_key
        headers["anthropic-version"] = "2023-06-01"
        payload: Dict[str, Any] = {
            "model": eff_model,
            "max_tokens": 8,
            "messages": [{"role": "user", "content": "Reply OK"}],
        }
    else:
        if eff_key:
            headers["Authorization"] = f"Bearer {eff_key}"
        if prov == "openrouter" or "openrouter.ai" in endpoint.lower():
            headers["HTTP-Referer"] = "https://podlocal.madvincent.app"
            headers["X-Title"] = "PodLocal"
        payload = {
            "model": eff_model or "local-model",
            "max_tokens": 8,
            "temperature": 0,
            "messages": [{"role": "user", "content": "Reply OK"}],
        }

    req = Request(
        endpoint,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    try:
        with http_open(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
        latency_ms = int(round((time.perf_counter() - t0) * 1000))
        json.loads(raw)
        return {
            "ok": True,
            "provider": prov,
            "model": eff_model,
            "latency_ms": latency_ms,
            "message": f"Connected to {preset['name']} ({eff_model}) in {latency_ms} ms.",
        }
    except HTTPError as exc:
        latency_ms = int(round((time.perf_counter() - t0) * 1000))
        err_detail = ""
        try:
            body_text = exc.read().decode("utf-8", errors="replace")
            parsed_err = json.loads(body_text)
            if isinstance(parsed_err, dict):
                err_obj = parsed_err.get("error")
                if isinstance(err_obj, dict) and err_obj.get("message"):
                    err_detail = str(err_obj["message"])[:220]
                elif isinstance(err_obj, str):
                    err_detail = err_obj[:220]
        except Exception:
            pass
        return {
            "ok": False,
            "provider": prov,
            "model": eff_model,
            "latency_ms": latency_ms,
            "message": f"HTTP {exc.code} from {preset['name']}: {err_detail or exc.reason}",
        }
    except (URLError, OSError, ValueError) as exc:
        latency_ms = int(round((time.perf_counter() - t0) * 1000))
        return {
            "ok": False,
            "provider": prov,
            "model": eff_model,
            "latency_ms": latency_ms,
            "message": f"Connection failed for {preset['name']}: {exc}",
        }
