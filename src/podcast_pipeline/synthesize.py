"""Standalone Stage-3 LLM synthesis & EN->ZH bilingual translation engine.

Zero third-party dependencies (Python stdlib `urllib.request` + `json` only).
Allows running the full Local Podwise pipeline completely standalone without
requiring Claude Code / Antigravity / external SDKs.

Supported `--llm` providers:
- `auto`: probes running local Ollama (`OLLAMA_HOST` or `http://127.0.0.1:11434`),
  then falls back to `OPENAI_API_KEY` (or localhost `OPENAI_BASE_URL`),
  then `ANTHROPIC_API_KEY`.
- `ollama:<model>`: local Ollama OpenAI-compatible endpoint (`/v1/chat/completions`)
- `openai:<model>`: OpenAI or any OpenAI-compatible API (DeepSeek, OpenRouter,
  LM Studio, vLLM, MLX-LM server via `OPENAI_BASE_URL` + `OPENAI_API_KEY`)
- `anthropic:<model>`: Anthropic Messages API (`ANTHROPIC_API_KEY`)
"""

from __future__ import annotations

from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from podcast_pipeline.config_store import (
    PROVIDER_PRESETS_BY_ID,
    SUPPORTED_TARGET_LANGUAGES,
    get_target_language_info,
    load_config,
    normalize_target_language,
    resolve_saved_llm_config,
)
from podcast_pipeline.render_notion_md import (
    detect_bilingual,
    format_hhmmss,
    parse_seconds,
)

DEFAULT_PROMPT_PATH = Path(__file__).resolve().parents[2] / "prompts" / "podwise_synthesis.md"
DEFAULT_OLLAMA_HOST = "http://127.0.0.1:11434"
DEFAULT_OPENAI_BASE_URL = "https://api.openai.com/v1"
DEFAULT_ANTHROPIC_BASE_URL = "https://api.anthropic.com/v1"
DEFAULT_OPENAI_MODEL = "gpt-6.2-sol"
DEFAULT_ANTHROPIC_MODEL = "claude-sonnet-5-5"
DEFAULT_OLLAMA_MODEL = "qwen3:8b"
DEFAULT_MAX_TRANSCRIPT_CHARS = 48_000
DEFAULT_TURN_BATCH_CHARS = 12_000
DEFAULT_TURN_BATCH_SIZE = 28

_PREFERRED_OLLAMA_PREFIXES = (
    "qwen3",
    "gemma4",
    "llama4",
    "deepseek-r1",
    "qwen2.5",
    "llama3.3",
    "deepseek",
    "mistral",
)

_THINK_TAG_RE = re.compile(r"<think>.*?</think>", re.DOTALL | re.IGNORECASE)
_CODE_FENCE_RE = re.compile(r"```(?:json|JSON)?\s*\n(.*?)```", re.DOTALL)
_CJK_RE = re.compile(r"[\u4e00-\u9fff]")
_LATIN_RE = re.compile(r"[A-Za-z]")


class SynthesisError(RuntimeError):
    """Raised when LLM configuration, transport, or JSON synthesis fails."""


@dataclass
class LLMConfig:
    """Resolved LLM provider configuration."""

    provider: str  # "ollama" | "openai" | "anthropic"
    model: str
    base_url: str
    api_key: Optional[str] = None
    timeout: int = 300


# ---------------------------------------------------------------------------
# Provider auto-detection & configuration
# ---------------------------------------------------------------------------


def _is_local_url(url: str) -> bool:
    low = url.lower()
    return any(
        host in low
        for host in ("://localhost", "://127.0.0.1", "://0.0.0.0", "://[::1]")
    )


def probe_ollama_models(host: Optional[str] = None, timeout: float = 2.0) -> List[str]:
    """Return list of installed Ollama model names if a local Ollama server is running."""
    base = (host or os.environ.get("OLLAMA_HOST") or DEFAULT_OLLAMA_HOST).strip().rstrip("/")
    if not base.startswith(("http://", "https://")):
        base = f"http://{base}"
    req = Request(f"{base}/api/tags", headers={"Accept": "application/json"}, method="GET")
    try:
        with urlopen(req, timeout=timeout) as resp:
            payload = json.loads(resp.read().decode("utf-8", errors="replace"))
    except (OSError, URLError, HTTPError, ValueError):
        return []
    models = payload.get("models")
    if not isinstance(models, list):
        return []
    names: List[str] = []
    for item in models:
        if isinstance(item, dict) and item.get("name"):
            names.append(str(item["name"]))
    return names


def _pick_best_ollama_model(models: Sequence[str]) -> str:
    if not models:
        return DEFAULT_OLLAMA_MODEL
    for prefix in _PREFERRED_OLLAMA_PREFIXES:
        for name in models:
            if name.lower().startswith(prefix):
                return name
    return models[0]


def resolve_llm_config(
    llm: str = "auto",
    *,
    timeout: int = 300,
    ollama_probe: Optional[Callable[[Optional[str]], List[str]]] = None,
    config_path: Optional[Path | str] = None,
) -> LLMConfig:
    """Resolve `--llm` specifier into an `LLMConfig`.

    Accepted formats:
    - `auto`: saved `~/.podlocal/config.json` -> local Ollama -> env keys
      (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `DEEPSEEK_API_KEY`,
      `OPENROUTER_API_KEY`, `SILICONFLOW_API_KEY`)
    - `<provider>:<model>` for any preset (`ollama`, `gemini`, `deepseek`, `openrouter`,
      `siliconflow`, `openai`, `anthropic`, `lmstudio`, `custom`)
    """
    spec = (llm or "auto").strip()
    probe_fn = ollama_probe or probe_ollama_models

    if spec.lower() == "auto":
        # 1. User-saved settings from ~/.podlocal/config.json (or PODLOCAL_CONFIG_PATH)
        saved = resolve_saved_llm_config(config_path=config_path, timeout=timeout)
        if saved is not None:
            return LLMConfig(
                provider=str(saved["provider"]),
                model=str(saved["model"]),
                base_url=str(saved["base_url"]),
                api_key=saved.get("api_key"),
                timeout=timeout,
            )

        # 2. Auto-detect local Ollama
        ollama_host = (os.environ.get("OLLAMA_HOST") or DEFAULT_OLLAMA_HOST).strip().rstrip("/")
        if not ollama_host.startswith(("http://", "https://")):
            ollama_host = f"http://{ollama_host}"
        ollama_models = probe_fn(ollama_host)
        if ollama_models:
            return LLMConfig(
                provider="ollama",
                model=_pick_best_ollama_model(ollama_models),
                base_url=f"{ollama_host}/v1/chat/completions",
                api_key=None,
                timeout=timeout,
            )

        # 3. Standard environment variables
        openai_key = os.environ.get("OPENAI_API_KEY", "").strip()
        openai_base = os.environ.get("OPENAI_BASE_URL", "").strip()
        if openai_key or (openai_base and _is_local_url(openai_base)):
            base = (openai_base or DEFAULT_OPENAI_BASE_URL).rstrip("/")
            endpoint = base if base.endswith("/chat/completions") else f"{base}/chat/completions"
            model = os.environ.get("OPENAI_MODEL", "").strip() or DEFAULT_OPENAI_MODEL
            return LLMConfig(
                provider="openai",
                model=model,
                base_url=endpoint,
                api_key=openai_key or None,
                timeout=timeout,
            )

        anthropic_key = os.environ.get("ANTHROPIC_API_KEY", "").strip()
        if anthropic_key:
            base = (os.environ.get("ANTHROPIC_BASE_URL") or DEFAULT_ANTHROPIC_BASE_URL).rstrip("/")
            endpoint = base if base.endswith("/messages") else f"{base}/messages"
            model = os.environ.get("ANTHROPIC_MODEL", "").strip() or DEFAULT_ANTHROPIC_MODEL
            return LLMConfig(
                provider="anthropic",
                model=model,
                base_url=endpoint,
                api_key=anthropic_key,
                timeout=timeout,
            )

        for preset_id in ("gemini", "deepseek", "openrouter", "siliconflow", "groq", "together", "mistral", "xai"):
            preset = PROVIDER_PRESETS_BY_ID[preset_id]
            env_key = os.environ.get(preset["env_var"], "").strip()
            if env_key:
                base = preset["default_base_url"].rstrip("/")
                return LLMConfig(
                    provider=preset_id,
                    model=preset["default_model"],
                    base_url=f"{base}/chat/completions",
                    api_key=env_key,
                    timeout=timeout,
                )

        raise SynthesisError(
            "No LLM provider configured for synthesis.\n"
            "Choose one of these zero-setup options:\n"
            "  1. Web UI Settings: open PodLocal -> Settings (⚙️) to pick Ollama, Gemini Free Tier, DeepSeek, or OpenRouter\n"
            "  2. Local Ollama (100% free & private): run `ollama serve && ollama pull qwen3:8b`, "
            "then pass `--llm ollama:qwen3:8b`\n"
            "  3. OpenAI-compatible API (Gemini / DeepSeek / OpenRouter / Groq / OpenAI / LM Studio): "
            "export `OPENAI_API_KEY` (or `GEMINI_API_KEY` / `DEEPSEEK_API_KEY` / `GROQ_API_KEY`), then pass `--llm openai:gpt-6.2-sol`\n"
            "  4. Anthropic Claude: export `ANTHROPIC_API_KEY`, then pass `--llm anthropic:claude-sonnet-5-5`"
        )

    if ":" in spec:
        provider, model = spec.split(":", 1)
    else:
        provider, model = spec, ""
    provider = provider.strip().lower()
    model = model.strip()

    saved_cfg = load_config(config_path)
    saved_prov = (saved_cfg.get("providers") or {}).get(provider) or {}

    if provider == "ollama":
        ollama_host = (
            os.environ.get("OLLAMA_HOST")
            or saved_prov.get("base_url")
            or DEFAULT_OLLAMA_HOST
        ).strip().rstrip("/")
        if ollama_host.endswith("/v1"):
            ollama_host = ollama_host[:-3]
        if not ollama_host.startswith(("http://", "https://")):
            ollama_host = f"http://{ollama_host}"
        if not model:
            models = probe_fn(ollama_host)
            model = _pick_best_ollama_model(models)
        return LLMConfig(
            provider="ollama",
            model=model,
            base_url=f"{ollama_host}/v1/chat/completions",
            api_key=os.environ.get("OLLAMA_API_KEY") or saved_prov.get("api_key") or None,
            timeout=timeout,
        )

    if provider == "openai":
        base = (
            os.environ.get("OPENAI_BASE_URL")
            or saved_prov.get("base_url")
            or DEFAULT_OPENAI_BASE_URL
        ).strip().rstrip("/")
        api_key = os.environ.get("OPENAI_API_KEY", "").strip() or saved_prov.get("api_key") or None
        if not api_key and not _is_local_url(base):
            raise SynthesisError(
                "OPENAI_API_KEY environment variable is required for `--llm openai:...` "
                "(unless `OPENAI_BASE_URL` points to a local server such as LM Studio / vLLM / MLX-LM)."
            )
        endpoint = base if base.endswith("/chat/completions") else f"{base}/chat/completions"
        return LLMConfig(
            provider="openai",
            model=model or os.environ.get("OPENAI_MODEL", "").strip() or saved_prov.get("model") or DEFAULT_OPENAI_MODEL,
            base_url=endpoint,
            api_key=api_key,
            timeout=timeout,
        )

    if provider == "anthropic":
        api_key = os.environ.get("ANTHROPIC_API_KEY", "").strip() or saved_prov.get("api_key") or None
        if not api_key:
            raise SynthesisError(
                "ANTHROPIC_API_KEY environment variable is required for `--llm anthropic:...`."
            )
        base = (
            os.environ.get("ANTHROPIC_BASE_URL")
            or saved_prov.get("base_url")
            or DEFAULT_ANTHROPIC_BASE_URL
        ).strip().rstrip("/")
        endpoint = base if base.endswith("/messages") else f"{base}/messages"
        return LLMConfig(
            provider="anthropic",
            model=model or os.environ.get("ANTHROPIC_MODEL", "").strip() or saved_prov.get("model") or DEFAULT_ANTHROPIC_MODEL,
            base_url=endpoint,
            api_key=api_key,
            timeout=timeout,
        )

    if provider in PROVIDER_PRESETS_BY_ID:
        preset = PROVIDER_PRESETS_BY_ID[provider]
        base = (saved_prov.get("base_url") or preset["default_base_url"]).strip().rstrip("/")
        env_var = preset.get("env_var") or ""
        api_key = (
            (os.environ.get(env_var, "").strip() if env_var else "")
            or saved_prov.get("api_key")
            or None
        )
        if not base:
            raise SynthesisError(f"Base URL is required for provider {provider!r}.")
        if preset.get("requires_api_key") and not api_key and not _is_local_url(base):
            raise SynthesisError(
                f"{env_var or 'API key'} is required for `--llm {provider}:...` "
                "(or configure it in PodLocal Web UI Settings)."
            )
        endpoint = base if base.endswith("/chat/completions") else f"{base}/chat/completions"
        return LLMConfig(
            provider=provider,
            model=model or saved_prov.get("model") or preset["default_model"],
            base_url=endpoint,
            api_key=api_key,
            timeout=timeout,
        )

    raise SynthesisError(
        f"Unsupported LLM provider {provider!r} in {spec!r}. "
        f"Supported prefixes: `auto`, {', '.join(f'`{p}:<model>`' for p in PROVIDER_PRESETS_BY_ID.keys())}."
    )


# ---------------------------------------------------------------------------
# Stdlib HTTP transport & JSON extraction
# ---------------------------------------------------------------------------


def call_llm(
    config: LLMConfig,
    system_prompt: str,
    user_prompt: str,
    *,
    temperature: float = 0.2,
    max_tokens: int = 8192,
) -> str:
    """Invoke the configured LLM over HTTP using stdlib `urllib.request`."""
    headers: Dict[str, str] = {
        "Content-Type": "application/json",
        "Accept": "application/json",
    }

    if config.provider == "anthropic":
        if not config.api_key:
            raise SynthesisError("Missing ANTHROPIC_API_KEY for Anthropic provider.")
        headers["x-api-key"] = config.api_key
        headers["anthropic-version"] = "2023-06-01"
        body: Dict[str, Any] = {
            "model": config.model,
            "max_tokens": max_tokens,
            "temperature": temperature,
            "system": system_prompt,
            "messages": [{"role": "user", "content": user_prompt}],
        }
    else:
        if config.api_key:
            headers["Authorization"] = f"Bearer {config.api_key}"
        if config.provider == "openrouter" or "openrouter.ai" in config.base_url.lower():
            headers["HTTP-Referer"] = "https://podlocal.madvincent.app"
            headers["X-Title"] = "PodLocal"
        body = {
            "model": config.model,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "temperature": temperature,
            "max_tokens": max_tokens,
        }

    encoded = json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = Request(config.base_url, data=encoded, headers=headers, method="POST")

    try:
        with urlopen(req, timeout=config.timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
    except HTTPError as exc:
        err_body = ""
        try:
            err_body = exc.read().decode("utf-8", errors="replace")[:600]
        except OSError:
            pass
        raise SynthesisError(
            f"{config.provider} API returned HTTP {exc.code} for model {config.model!r}: {err_body or exc.reason}"
        ) from exc
    except (URLError, OSError) as exc:
        hint = ""
        if config.provider == "ollama":
            hint = " Is Ollama running? Start it with `ollama serve`."
        raise SynthesisError(
            f"Failed to connect to {config.provider} at {config.base_url}: {exc}.{hint}"
        ) from exc

    try:
        data = json.loads(raw)
    except ValueError as exc:
        raise SynthesisError(f"{config.provider} returned non-JSON response: {raw[:300]}") from exc

    if config.provider != "anthropic":
        choices = data.get("choices") or []
        if not choices or not isinstance(choices[0], dict):
            raise SynthesisError(f"Unexpected {config.provider} response shape (missing choices): {raw[:300]}")
        message = choices[0].get("message") or {}
        content = message.get("content")
        if isinstance(content, list):
            parts = [str(p.get("text") or "") for p in content if isinstance(p, dict)]
            return "\n".join(parts).strip()
        if not isinstance(content, str) or not content.strip():
            raise SynthesisError(f"Empty content in {config.provider} response.")
        return content.strip()

    # Anthropic Messages API response
    content_blocks = data.get("content") or []
    texts = [
        str(block.get("text") or "")
        for block in content_blocks
        if isinstance(block, dict) and block.get("type") == "text"
    ]
    joined = "\n".join(t for t in texts if t).strip()
    if not joined:
        raise SynthesisError(f"Empty text content in Anthropic response: {raw[:300]}")
    return joined


def extract_json_object(raw_text: str) -> Dict[str, Any]:
    """Robustly extract a JSON object from LLM output (handles `<think>` and ```json fences)."""
    cleaned = _THINK_TAG_RE.sub("", str(raw_text or "")).strip()
    if not cleaned:
        raise SynthesisError("LLM returned empty response when JSON was expected.")

    # 1. Direct parse
    try:
        parsed = json.loads(cleaned)
        if isinstance(parsed, dict):
            return parsed
    except ValueError:
        pass

    # 2. Fenced code blocks (try all matches, preferring the largest valid dict)
    fence_candidates: List[Dict[str, Any]] = []
    for match in _CODE_FENCE_RE.finditer(cleaned):
        candidate = match.group(1).strip()
        try:
            parsed = json.loads(candidate)
            if isinstance(parsed, dict):
                fence_candidates.append(parsed)
        except ValueError:
            continue
    if fence_candidates:
        return max(fence_candidates, key=lambda d: len(json.dumps(d, ensure_ascii=False)))

    # 3. Balanced top-level `{ ... }` scan respecting JSON strings and escape sequences
    start = cleaned.find("{")
    while start != -1:
        depth = 0
        in_str = False
        escape = False
        for idx in range(start, len(cleaned)):
            ch = cleaned[idx]
            if in_str:
                if escape:
                    escape = False
                elif ch == "\\":
                    escape = True
                elif ch == '"':
                    in_str = False
                continue
            if ch == '"':
                in_str = True
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    snippet = cleaned[start : idx + 1]
                    try:
                        parsed = json.loads(snippet)
                        if isinstance(parsed, dict):
                            return parsed
                    except ValueError:
                        break
        start = cleaned.find("{", start + 1)

    raise SynthesisError(
        f"Could not extract a valid JSON object from LLM response (preview: {cleaned[:280]!r})."
    )


# ---------------------------------------------------------------------------
# Normalization for both `render_notion_md.py` and Web UI
# ---------------------------------------------------------------------------


def _first_str(d: Dict[str, Any], keys: Sequence[str]) -> str:
    for k in keys:
        v = d.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return ""


def _infer_bilingual_from_inputs(
    metadata: Dict[str, Any],
    turns: Sequence[Dict[str, Any]],
) -> bool:
    lang_info = metadata.get("language")
    if isinstance(lang_info, dict):
        if isinstance(lang_info.get("is_bilingual"), bool) and lang_info["is_bilingual"]:
            return True
        primary = str(lang_info.get("primary") or "").lower()
        if primary.startswith("en"):
            return True
        if primary.startswith("zh"):
            return False

    # Inspect transcript sample
    sample_text = " ".join(str(t.get("text") or "") for t in turns[:60])
    cjk_count = len(_CJK_RE.findall(sample_text))
    latin_count = len(_LATIN_RE.findall(sample_text))
    if latin_count > 120 and cjk_count < latin_count * 0.12:
        return True
    return False


def _normalize_turn(turn: Dict[str, Any], default_start: float = 0.0) -> Dict[str, Any]:
    start = parse_seconds(turn.get("start"))
    if start is None:
        start = parse_seconds(turn.get("time") or turn.get("timestamp"))
    if start is None:
        start = default_start
    end = parse_seconds(turn.get("end"))
    text = _first_str(turn, ("text", "content", "original"))
    zh = _first_str(turn, ("translation", "zh", "text_zh")) or None
    speaker = (_first_str(turn, ("speaker", "name")) or "Speaker").rstrip(":： ")
    out: Dict[str, Any] = {
        "speaker": speaker,
        "time": format_hhmmss(start),
        "start": round(float(start), 3),
        "text": text,
        "translation": zh,
    }
    if end is not None and end >= start:
        out["end"] = round(float(end), 3)
    return out


def _assign_turns_to_chapters(
    chapters: List[Dict[str, Any]],
    turns: List[Dict[str, Any]],
    *,
    is_bilingual: bool,
) -> List[Dict[str, Any]]:
    if not chapters:
        if not turns:
            return []
        first_start = float(turns[0].get("start") or 0.0)
        return [
            {
                "title": "Full Transcript",
                "title_zh": "完整逐字稿" if is_bilingual else None,
                "time": format_hhmmss(first_start),
                "start": round(first_start, 3),
                "summary": "",
                "summary_zh": None,
                "turns": turns,
            }
        ]

    out: List[Dict[str, Any]] = []
    starts: List[float] = []
    for ch in chapters:
        ch_copy = dict(ch)
        ch_copy["turns"] = []
        out.append(ch_copy)
        starts.append(float(ch_copy.get("start") or 0.0))

    for turn in turns:
        t_start = float(turn.get("start") or 0.0)
        target_idx = 0
        for idx, ch_start in enumerate(starts):
            if t_start >= ch_start - 0.5:
                target_idx = idx
            else:
                break
        out[target_idx]["turns"].append(turn)

    return out


def normalize_notes_for_ui(
    notes: Dict[str, Any],
    metadata: Optional[Dict[str, Any]] = None,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """Normalize any `notes.json` variant into the canonical Podwise §5 schema.

    Guarantees consistent shapes for both `render_notion_md.py` AND the Local Podwise Web UI:
    - `is_bilingual`: bool
    - `speaker_map`: dict[str, str]
    - `summary`: `{"text": str, "translation": str | None}`
    - `takeaways`: `[{"text": str, "translation": str | None}]`
    - `qas`: `[{"question": str, "question_zh": str | None, "answer": str, "answer_zh": str | None}]`
    - `keywords`: `[{"term": str, "description": str, "term_zh": str | None, "description_zh": str | None}]`
    - `highlights`: `[{"time": "HH:MM:SS", "start": float, "text": str, "translation": str | None, "speaker": str | None}]`
    - `mindmap`: `[{"title": str, "title_zh": str | None, "chapters": [{"title": str, "title_zh": str | None, "bullets": [{"text": str, "translation": str | None}]}]}]`
    - `chapters`: `[{"title": str, "title_zh": str | None, "time": "HH:MM:SS", "start": float, "summary": str, "summary_zh": str | None, "turns": [{"speaker": str, "time": "HH:MM:SS", "start": float, "end"?: float, "text": str, "translation": str | None}]}]`
    """
    meta = metadata if isinstance(metadata, dict) else {}
    src = notes if isinstance(notes, dict) else {}
    bilingual = detect_bilingual(meta, src)

    # Summary
    raw_summary = src.get("summary")
    if isinstance(raw_summary, dict):
        sum_text = _first_str(raw_summary, ("text", "original", "content", "en"))
        sum_zh = _first_str(raw_summary, ("translation", "zh", "text_zh", "translated")) or None
    elif isinstance(raw_summary, str):
        sum_text = raw_summary.strip()
        sum_zh = _first_str(src, ("summary_zh", "summary_translation", "summary_translated")) or None
    else:
        sum_text = ""
        sum_zh = None

    # Takeaways
    takeaways_out: List[Dict[str, Any]] = []
    parallel_zh = src.get("takeaways_translated") or []
    for idx, item in enumerate(src.get("takeaways") or []):
        if isinstance(item, str):
            text = item.strip()
            zh = str(parallel_zh[idx]).strip() if idx < len(parallel_zh) and parallel_zh[idx] else None
        elif isinstance(item, dict):
            text = _first_str(item, ("text", "original", "content", "en"))
            zh = _first_str(item, ("translation", "zh", "text_zh", "translated")) or (
                str(parallel_zh[idx]).strip() if idx < len(parallel_zh) and parallel_zh[idx] else None
            )
        else:
            continue
        if text:
            takeaways_out.append({"text": text, "translation": zh if bilingual else None})

    # Q&A
    qas_out: List[Dict[str, Any]] = []
    for item in (src.get("qas") or src.get("qa") or []):
        if not isinstance(item, dict):
            continue
        q = _first_str(item, ("question", "q"))
        a = _first_str(item, ("answer", "a"))
        if not q and not a:
            continue
        q_zh = _first_str(item, ("question_zh", "question_translation", "question_translated", "q_zh")) or None
        a_zh = _first_str(item, ("answer_zh", "answer_translation", "answer_translated", "a_zh")) or None
        qas_out.append(
            {
                "question": q,
                "question_zh": q_zh if bilingual else None,
                "answer": a,
                "answer_zh": a_zh if bilingual else None,
            }
        )

    # Keywords
    keywords_out: List[Dict[str, Any]] = []
    for item in src.get("keywords") or []:
        if not isinstance(item, dict):
            continue
        term = _first_str(item, ("term", "key", "word", "name"))
        desc = _first_str(item, ("description", "desc", "definition"))
        if not term and not desc:
            continue
        term_zh = _first_str(item, ("term_zh", "term_translation", "key_zh", "translation")) or None
        desc_zh = _first_str(
            item, ("description_zh", "description_translation", "desc_zh", "desc_translated")
        ) or None
        keywords_out.append(
            {
                "term": term,
                "description": desc,
                "term_zh": term_zh if bilingual else None,
                "description_zh": desc_zh if bilingual else None,
            }
        )

    # Highlights
    highlights_out: List[Dict[str, Any]] = []
    for item in src.get("highlights") or []:
        if not isinstance(item, dict):
            continue
        text = _first_str(item, ("text", "content", "quote"))
        if not text:
            continue
        raw_ts = item.get("start")
        if raw_ts is None:
            raw_ts = item.get("start_seconds")
        if raw_ts is None:
            raw_ts = item.get("time") if item.get("time") is not None else item.get("timestamp")
        secs = parse_seconds(raw_ts) or 0.0
        zh = _first_str(item, ("translation", "zh", "text_zh", "content_zh")) or None
        speaker = _first_str(item, ("speaker", "name")) or None
        highlights_out.append(
            {
                "time": format_hhmmss(secs),
                "start": round(float(secs), 3),
                "text": text,
                "translation": zh if bilingual else None,
                "speaker": speaker,
            }
        )

    # Mindmap
    raw_parts = src.get("mindmap") or src.get("mindmap_parts") or []
    raw_parts_zh = src.get("mindmap_zh") or src.get("mindmap_parts_translated") or []
    mindmap_out: List[Dict[str, Any]] = []
    for p_idx, part in enumerate(raw_parts):
        if not isinstance(part, dict):
            continue
        p_zh_ref = raw_parts_zh[p_idx] if p_idx < len(raw_parts_zh) and isinstance(raw_parts_zh[p_idx], dict) else {}
        p_title = _first_str(part, ("title", "name"))
        if not p_title:
            continue
        p_title_zh = (
            _first_str(part, ("title_zh", "title_translation", "title_translated"))
            or _first_str(p_zh_ref, ("title", "name"))
            or None
        )
        raw_chs = part.get("chapters") or part.get("children") or []
        raw_chs_zh = p_zh_ref.get("chapters") or p_zh_ref.get("children") or []
        chs_out: List[Dict[str, Any]] = []
        for c_idx, ch in enumerate(raw_chs):
            if isinstance(ch, str):
                chs_out.append({"title": ch.strip(), "title_zh": None, "bullets": []})
                continue
            if not isinstance(ch, dict):
                continue
            c_zh_ref = raw_chs_zh[c_idx] if c_idx < len(raw_chs_zh) and isinstance(raw_chs_zh[c_idx], dict) else {}
            c_title = _first_str(ch, ("title", "name"))
            c_title_zh = (
                _first_str(ch, ("title_zh", "title_translation", "title_translated"))
                or _first_str(c_zh_ref, ("title", "name"))
                or None
            )
            raw_bullets = ch.get("bullets") or ch.get("items") or ch.get("children") or []
            raw_bullets_zh = c_zh_ref.get("bullets") or c_zh_ref.get("items") or c_zh_ref.get("children") or []
            bullets_out: List[Dict[str, Any]] = []
            for b_idx, b in enumerate(raw_bullets):
                b_zh_ref = raw_bullets_zh[b_idx] if b_idx < len(raw_bullets_zh) else None
                if isinstance(b, str):
                    b_text = b.strip()
                    b_zh = b_zh_ref.strip() if isinstance(b_zh_ref, str) and b_zh_ref.strip() else None
                elif isinstance(b, dict):
                    b_text = _first_str(b, ("text", "original", "content", "title"))
                    b_zh = _first_str(b, ("translation", "zh", "text_zh")) or (
                        b_zh_ref.strip() if isinstance(b_zh_ref, str) and b_zh_ref.strip() else None
                    )
                else:
                    continue
                if b_text:
                    bullets_out.append({"text": b_text, "translation": b_zh if bilingual else None})
            if c_title or bullets_out:
                chs_out.append(
                    {
                        "title": c_title,
                        "title_zh": c_title_zh if bilingual else None,
                        "bullets": bullets_out,
                    }
                )
        mindmap_out.append(
            {
                "title": p_title,
                "title_zh": p_title_zh if bilingual else None,
                "chapters": chs_out,
            }
        )

    # Chapters & turns
    raw_chapters = list(src.get("chapters") or [])
    chapters_out: List[Dict[str, Any]] = []
    has_embedded_turns = False
    for ch in raw_chapters:
        if not isinstance(ch, dict):
            continue
        raw_ts = ch.get("start")
        if raw_ts is None:
            raw_ts = ch.get("start_seconds")
        if raw_ts is None:
            raw_ts = ch.get("time") if ch.get("time") is not None else ch.get("timestamp")
        ch_start = parse_seconds(raw_ts) or 0.0
        ch_turns_raw = ch.get("turns") or ch.get("transcript") or []
        norm_turns = [
            _normalize_turn(t, default_start=ch_start)
            for t in ch_turns_raw
            if isinstance(t, dict) and _first_str(t, ("text", "content", "original"))
        ]
        if norm_turns:
            has_embedded_turns = True
        chapters_out.append(
            {
                "title": _first_str(ch, ("title", "name")) or "Chapter",
                "title_zh": _first_str(ch, ("title_zh", "title_translation", "title_translated")) if bilingual else None,
                "time": format_hhmmss(ch_start),
                "start": round(float(ch_start), 3),
                "summary": _first_str(ch, ("summary", "description")),
                "summary_zh": _first_str(ch, ("summary_zh", "summary_translation", "summary_translated")) if bilingual else None,
                "turns": norm_turns,
            }
        )

    if not has_embedded_turns:
        flat_raw = (
            src.get("transcript")
            or src.get("transcripts")
            or src.get("turns")
            or fallback_transcript
            or []
        )
        flat_norm = [
            _normalize_turn(t)
            for t in flat_raw
            if isinstance(t, dict) and _first_str(t, ("text", "content", "original"))
        ]
        if flat_norm:
            chapters_out = _assign_turns_to_chapters(chapters_out, flat_norm, is_bilingual=bilingual)

    speaker_map = src.get("speaker_map") if isinstance(src.get("speaker_map"), dict) else {}
    episode_id = str(src.get("episode_id") or meta.get("episode_id") or "")
    raw_target_lang = src.get("target_language") or src.get("translation_language")
    if bilingual:
        try:
            norm_target_lang: Optional[str] = normalize_target_language(raw_target_lang, default="zh")
            if norm_target_lang == "none":
                norm_target_lang = "zh"
        except ValueError:
            norm_target_lang = "zh"
    else:
        norm_target_lang = None

    # Optional v1.3 Sponsor Segments: [{start, end, label}]
    sponsor_segments_out: List[Dict[str, Any]] = []
    for seg in (src.get("sponsor_segments") or src.get("sponsorSegments") or []):
        if not isinstance(seg, dict):
            continue
        s_start = parse_seconds(seg.get("start"))
        s_end = parse_seconds(seg.get("end"))
        if s_start is None or s_end is None or s_end <= s_start:
            continue
        label = _first_str(seg, ("label", "title", "sponsor", "name")) or "Sponsor"
        sponsor_segments_out.append(
            {
                "start": round(max(0.0, float(s_start)), 3),
                "end": round(float(s_end), 3),
                "label": label,
            }
        )
    sponsor_segments_out.sort(key=lambda item: item["start"])

    # Optional v1.3 Mentioned Resources (Books, Papers, Tools, Links)
    _resource_cat_map = {
        "book": "Book",
        "books": "Book",
        "paper": "Paper",
        "papers": "Paper",
        "research": "Paper",
        "tool": "Tool",
        "tools": "Tool",
        "app": "Tool",
        "software": "Tool",
        "repo": "Tool",
        "project": "Tool",
        "link": "Link",
        "links": "Link",
        "website": "Link",
        "article": "Article",
        "blog": "Article",
        "podcast": "Podcast",
        "video": "Video",
    }
    resources_out: List[Dict[str, Any]] = []
    for res in (src.get("resources") or src.get("mentioned_resources") or []):
        if not isinstance(res, dict):
            continue
        r_title = _first_str(res, ("title", "name"))
        if not r_title:
            continue
        raw_cat = _first_str(res, ("category", "type", "kind")) or "Link"
        r_cat = _resource_cat_map.get(raw_cat.lower(), raw_cat)
        r_ctx = _first_str(res, ("context", "description", "note", "reason"))
        raw_ts = res.get("start")
        if raw_ts is None:
            raw_ts = res.get("start_seconds")
        if raw_ts is None:
            raw_ts = res.get("time") if res.get("time") is not None else res.get("timestamp")
        r_secs = parse_seconds(raw_ts) or 0.0
        raw_url = _first_str(res, ("url", "link", "href"))
        r_url = raw_url if raw_url.startswith(("http://", "https://")) else None
        resources_out.append(
            {
                "title": r_title,
                "category": r_cat,
                "context": r_ctx,
                "time": format_hhmmss(r_secs),
                "start": round(max(0.0, float(r_secs)), 3),
                "url": r_url,
            }
        )

    return {
        "schema_version": str(src.get("schema_version") or "1.0"),
        "episode_id": episode_id,
        "is_bilingual": bilingual,
        "target_language": norm_target_lang,
        "speaker_map": {str(k): str(v) for k, v in speaker_map.items()},
        "summary": {
            "text": sum_text,
            "translation": sum_zh if bilingual else None,
        },
        "takeaways": takeaways_out,
        "qas": qas_out,
        "keywords": keywords_out,
        "highlights": highlights_out,
        "mindmap": mindmap_out,
        "chapters": chapters_out,
        "sponsor_segments": sponsor_segments_out,
        "resources": resources_out,
    }


# ---------------------------------------------------------------------------
# Prompt builders & chunked synthesis pipeline
# ---------------------------------------------------------------------------


def _load_synthesis_spec(prompt_path: Optional[Path] = None) -> str:
    path = prompt_path or DEFAULT_PROMPT_PATH
    if path.exists():
        return path.read_text(encoding="utf-8")
    return (
        "Produce Podwise-grade podcast notes in strict JSON with keys: "
        "schema_version, episode_id, is_bilingual, speaker_map, summary, takeaways, "
        "qas, keywords, highlights, mindmap, chapters."
    )


def _format_turns_for_prompt(turns: Sequence[Dict[str, Any]]) -> str:
    lines: List[str] = []
    for idx, t in enumerate(turns):
        ts = format_hhmmss(t.get("start") if t.get("start") is not None else t.get("time"))
        spk = str(t.get("speaker") or "Speaker 1")
        txt = str(t.get("text") or "").strip()
        if txt:
            lines.append(f"[{idx}] ({ts}) {spk}: {txt}")
    return "\n".join(lines)


def _sample_turns_for_overview(turns: Sequence[Dict[str, Any]], max_chars: int) -> str:
    """Build a full-arc transcript representation fitting inside `max_chars`."""
    full = _format_turns_for_prompt(turns)
    if len(full) <= max_chars:
        return full

    # Always keep the first 15 turns (introductions / speaker resolution)
    lines = full.splitlines()
    head = lines[:15]
    rest = lines[15:]
    budget = max(4000, max_chars - sum(len(x) + 1 for x in head) - 400)

    if not rest:
        return "\n".join(head)[:max_chars]

    # Evenly sample across the remaining turns so middle + ending are well represented
    avg_len = max(1, sum(len(x) + 1 for x in rest) // len(rest))
    target_count = max(10, min(len(rest), budget // avg_len))
    step = len(rest) / target_count
    picked: List[str] = []
    used = 0
    for i in range(target_count):
        line = rest[min(len(rest) - 1, int(i * step))]
        if used + len(line) + 1 > budget:
            break
        picked.append(line)
        used += len(line) + 1

    return (
        "\n".join(head)
        + f"\n\n[... evenly sampled {len(picked)} of {len(rest)} remaining turns across full episode ...]\n\n"
        + "\n".join(picked)
    )


def _batch_turns(
    turns: Sequence[Dict[str, Any]],
    *,
    max_chars: int = DEFAULT_TURN_BATCH_CHARS,
    max_turns: int = DEFAULT_TURN_BATCH_SIZE,
) -> List[List[Dict[str, Any]]]:
    batches: List[List[Dict[str, Any]]] = []
    cur: List[Dict[str, Any]] = []
    cur_chars = 0
    for t in turns:
        t_len = len(str(t.get("text") or "")) + 40
        if cur and (len(cur) >= max_turns or cur_chars + t_len > max_chars):
            batches.append(cur)
            cur = [t]
            cur_chars = t_len
        else:
            cur.append(t)
            cur_chars += t_len
    if cur:
        batches.append(cur)
    return batches


def _compact_metadata(metadata: Dict[str, Any]) -> Dict[str, Any]:
    podcast = metadata.get("podcast") if isinstance(metadata.get("podcast"), dict) else {}
    episode = metadata.get("episode") if isinstance(metadata.get("episode"), dict) else {}
    return {
        "episode_id": metadata.get("episode_id"),
        "source_platform": metadata.get("source_platform"),
        "canonical_url": metadata.get("canonical_url"),
        "podcast_title": podcast.get("title"),
        "episode_title": episode.get("title"),
        "duration_seconds": episode.get("duration_seconds"),
        "duration_formatted": episode.get("duration_formatted"),
        "language": metadata.get("language"),
        "speakers_from_shownotes": metadata.get("speakers_from_shownotes") or [],
        "chapters_from_shownotes": metadata.get("chapters_from_shownotes") or [],
    }


def _apply_speaker_map(
    turns: Sequence[Dict[str, Any]],
    speaker_map: Dict[str, str],
) -> List[Dict[str, Any]]:
    mapped: List[Dict[str, Any]] = []
    for t in turns:
        nt = _normalize_turn(t)
        nt["speaker"] = speaker_map.get(nt["speaker"], nt["speaker"])
        mapped.append(nt)
    return mapped


def _resolve_bilingual_target(
    metadata: Dict[str, Any],
    raw_turns: Sequence[Dict[str, Any]],
    *,
    force_bilingual: Optional[bool],
    target_lang: Optional[str],
    config_path: Optional[Path | str] = None,
) -> Tuple[bool, Optional[str]]:
    """Determine `(is_bilingual, target_language_code)` cleanly across CLI, saved settings, and metadata."""
    if target_lang is not None:
        norm = normalize_target_language(target_lang)
        if norm == "none":
            return False, None
        return True, norm

    saved_lang = load_config(config_path).get("target_language") or "zh"

    if force_bilingual is False:
        return False, None
    if force_bilingual is True:
        return True, ("zh" if saved_lang == "none" else saved_lang)

    # Automatic detection respecting saved target_language preference
    if saved_lang == "none":
        return False, None

    lang_info = metadata.get("language")
    primary = ""
    if isinstance(lang_info, dict):
        primary = str(lang_info.get("primary") or "").strip().lower()
    inferred_bi = _infer_bilingual_from_inputs(metadata, raw_turns)
    if saved_lang == "zh":
        return (True, "zh") if inferred_bi else (False, None)
    # Non-ZH saved target language (e.g. ja, ko, es, en): enable bilingual unless primary already matches
    if primary and primary.startswith(saved_lang):
        return False, None
    return True, saved_lang


def _process_turn_batches(
    turns: Sequence[Dict[str, Any]],
    *,
    config: LLMConfig,
    speaker_map: Dict[str, str],
    keywords: Sequence[Dict[str, Any]],
    is_bilingual: bool,
    target_lang: Optional[str] = None,
    llm_caller: Callable[..., str],
    verbose: bool = False,
) -> List[Dict[str, Any]]:
    """Proofread (and optionally translate to `target_lang`) turns in context-safe batches."""
    glossary_lines = [
        f"- {kw.get('term', '')} -> {kw.get('term_zh') or kw.get('term', '')}"
        for kw in keywords[:30]
        if isinstance(kw, dict) and kw.get("term")
    ]
    glossary_block = "\n".join(glossary_lines) or "(none)"

    batches = _batch_turns(turns)
    processed: List[Dict[str, Any]] = []
    lang_info = get_target_language_info(target_lang or "zh")
    lang_desc = f"{lang_info['english_name']} ({lang_info['native_label']})"

    sys_prompt = (
        "You are an expert podcast transcript proofreader and bilingual translator. "
        "Return ONLY a valid JSON object matching `{\"turns\": [...]}` with no markdown prose outside JSON."
    )

    for b_idx, batch in enumerate(batches, start=1):
        if verbose:
            print(f"[synthesize] Processing transcript batch {b_idx}/{len(batches)} ({len(batch)} turns)...")
        batch_input = [
            {
                "speaker": speaker_map.get(str(t.get("speaker") or "Speaker 1"), str(t.get("speaker") or "Speaker 1")),
                "time": format_hhmmss(t.get("start") if t.get("start") is not None else t.get("time")),
                "start": round(float(parse_seconds(t.get("start")) or 0.0), 3),
                "end": round(float(parse_seconds(t.get("end")) or parse_seconds(t.get("start")) or 0.0), 3),
                "text": str(t.get("text") or "").strip(),
            }
            for t in batch
            if str(t.get("text") or "").strip()
        ]
        if not batch_input:
            continue

        bilingual_instruction = (
            f"Populate `translation` with fluent, domain-accurate {lang_desc} for EVERY turn."
            if is_bilingual
            else "Set `translation` to null for every turn."
        )
        user_prompt = (
            f"Proofread these {len(batch_input)} podcast transcript turns (fix ASR typos & punctuation only; "
            "preserve speaker attribution, timestamps, numbers, and full meaning — never drop or summarize turns).\n"
            f"{bilingual_instruction}\n\n"
            f"Speaker map: {json.dumps(speaker_map, ensure_ascii=False)}\n"
            f"Glossary:\n{glossary_block}\n\n"
            f"Input turns JSON:\n{json.dumps(batch_input, ensure_ascii=False)}\n\n"
            'Return strictly JSON: {"turns": [{"speaker": "...", "time": "HH:MM:SS", "start": 0.0, "end": 0.0, "text": "...", "translation": ...}]}'
        )
        try:
            raw_resp = llm_caller(config, sys_prompt, user_prompt, temperature=0.1, max_tokens=8192)
            parsed = extract_json_object(raw_resp)
            out_turns = parsed.get("turns")
            if isinstance(out_turns, list) and len(out_turns) >= max(1, len(batch_input) // 2):
                for idx_t, t in enumerate(out_turns):
                    if isinstance(t, dict) and t.get("text"):
                        nt = _normalize_turn(t)
                        if "end" not in nt and idx_t < len(batch_input):
                            nt["end"] = batch_input[idx_t]["end"]
                        processed.append(nt)
                continue
        except SynthesisError:
            pass

        # Safe fallback: never lose transcript turns even if a batch fails
        for fallback_t in batch_input:
            processed.append(_normalize_turn(fallback_t))

    return processed


def synthesize_notes(
    metadata: Dict[str, Any],
    shownotes: str,
    transcript_raw: Dict[str, Any],
    *,
    llm: str = "auto",
    force_bilingual: Optional[bool] = None,
    target_lang: Optional[str] = None,
    max_transcript_chars: int = DEFAULT_MAX_TRANSCRIPT_CHARS,
    prompt_path: Optional[Path] = None,
    config_path: Optional[Path | str] = None,
    llm_caller: Optional[Callable[..., str]] = None,
    ollama_probe: Optional[Callable[[Optional[str]], List[str]]] = None,
    verbose: bool = False,
) -> Dict[str, Any]:
    """Synthesize `notes.json` dict from `metadata`, `shownotes`, and `transcript_raw`."""
    config = resolve_llm_config(llm, ollama_probe=ollama_probe, config_path=config_path)
    caller = llm_caller or call_llm
    spec_text = _load_synthesis_spec(prompt_path)

    raw_turns = list(
        transcript_raw.get("turns")
        or transcript_raw.get("transcript")
        or transcript_raw.get("transcripts")
        or []
    )
    if not raw_turns:
        raise SynthesisError("Cannot synthesize notes: `transcript_raw.json` contains no transcript turns.")

    is_bilingual, resolved_target_lang = _resolve_bilingual_target(
        metadata,
        raw_turns,
        force_bilingual=force_bilingual,
        target_lang=target_lang,
        config_path=config_path,
    )

    formatted_full = _format_turns_for_prompt(raw_turns)
    needs_chunking = len(formatted_full) > max_transcript_chars
    compact_meta = _compact_metadata(metadata)
    shownotes_clipped = (shownotes or "").strip()[:8000]

    if is_bilingual:
        lang_info = get_target_language_info(resolved_target_lang or "zh")
        lang_desc = f"{lang_info['english_name']} ({lang_info['native_label']})"
        mode_directive = (
            f'Set `"is_bilingual": true` and `"target_language": "{lang_info["code"]}"`. '
            f'Populate ALL paired translation fields (`translation`, `question_zh`, `answer_zh`, '
            f'`term_zh`, `description_zh`, `title_zh`, `summary_zh`) in natural, idiomatic {lang_desc} '
            '(keep the exact JSON field names for schema compatibility even when translating to a non-Chinese language).'
        )
    else:
        mode_directive = (
            'Set `"is_bilingual": false` and `"target_language": null`, and keep all translation fields '
            '(`translation`, `*_zh`) as `null`.'
        )

    system_prompt = (
        "You are PodLocal's podcast synthesis engine. Follow the specification below strictly and "
        "return ONLY a single valid JSON object (no markdown commentary before or after the JSON).\n\n"
        + spec_text
    )

    v13_extras_directive = (
        "Also include two optional structured arrays when relevant (or empty `[]` if none appear):\n"
        '- `"sponsor_segments"`: `[{"start": <seconds>, "end": <seconds>, "label": "<Sponsor / Ad Read>"}]` '
        "for any clear sponsor/ad reads detected in the transcript.\n"
        '- `"resources"`: `[{"title": "<Book/Paper/Tool/Link>", "category": "Book|Paper|Tool|Link", '
        '"context": "<1-sentence why mentioned>", "time": "HH:MM:SS", "start": <seconds>, "url": "<https://... or null>"}]` '
        "for specific books, research papers, software tools, or URLs explicitly discussed."
    )

    if not needs_chunking:
        if verbose:
            print(
                f"[synthesize] Single-pass synthesis via {config.provider}:{config.model} "
                f"(bilingual={is_bilingual}, target_lang={resolved_target_lang})"
            )
        user_prompt = (
            f"Mode requirement: {mode_directive}\n\n"
            f"Optional v1.3 metadata:\n{v13_extras_directive}\n\n"
            f"Episode metadata:\n```json\n{json.dumps(compact_meta, ensure_ascii=False, indent=2)}\n```\n\n"
            f"Shownotes:\n{shownotes_clipped or '(none)'}\n\n"
            f"Transcript ({len(raw_turns)} turns):\n{formatted_full}\n\n"
            "Return the complete canonical `notes.json` object strictly matching Section 5 of the specification."
        )
        raw_response = caller(config, system_prompt, user_prompt, temperature=0.2, max_tokens=16384)
        parsed = extract_json_object(raw_response)
        parsed["is_bilingual"] = is_bilingual
        parsed["target_language"] = resolved_target_lang
        parsed.setdefault("episode_id", str(metadata.get("episode_id") or ""))

        normalized = normalize_notes_for_ui(parsed, metadata=metadata)
        # Guard: if the model dropped most turns in single-pass mode, restore full speaker-mapped turns
        embedded_count = sum(len(ch.get("turns") or []) for ch in normalized.get("chapters") or [])
        if embedded_count < max(1, len(raw_turns) // 2):
            spk_map = normalized.get("speaker_map") or {}
            if is_bilingual:
                repaired_turns = _process_turn_batches(
                    raw_turns,
                    config=config,
                    speaker_map=spk_map,
                    keywords=normalized.get("keywords") or [],
                    is_bilingual=True,
                    target_lang=resolved_target_lang,
                    llm_caller=caller,
                    verbose=verbose,
                )
            else:
                repaired_turns = _apply_speaker_map(raw_turns, spk_map)
            normalized["chapters"] = _assign_turns_to_chapters(
                normalized.get("chapters") or [],
                repaired_turns,
                is_bilingual=is_bilingual,
            )
        return normalized

    # Chunked pipeline for long episodes exceeding `max_transcript_chars`
    if verbose:
        print(
            f"[synthesize] Long transcript ({len(formatted_full)} chars > {max_transcript_chars}); "
            f"running 2-stage chunked synthesis via {config.provider}:{config.model}"
        )
    sampled = _sample_turns_for_overview(raw_turns, max_chars=max_transcript_chars)
    overview_prompt = (
        f"Mode requirement: {mode_directive}\n"
        f"Optional v1.3 metadata:\n{v13_extras_directive}\n"
        "Because this episode is long, generate the global structured notes and chapter outline now: "
        "`schema_version`, `episode_id`, `is_bilingual`, `target_language`, `speaker_map`, `summary`, `takeaways`, "
        "`qas`, `keywords`, `highlights`, `mindmap`, `sponsor_segments`, `resources`, and `chapters` (with `title`, `title_zh`, "
        "`time`, `start`, `summary`, `summary_zh`, and `turns: []` — full turns will be merged in Pass 2).\n\n"
        f"Episode metadata:\n```json\n{json.dumps(compact_meta, ensure_ascii=False, indent=2)}\n```\n\n"
        f"Shownotes:\n{shownotes_clipped or '(none)'}\n\n"
        f"Transcript overview ({len(raw_turns)} total turns):\n{sampled}\n\n"
        "Return ONLY the valid JSON object."
    )
    overview_raw = caller(config, system_prompt, overview_prompt, temperature=0.2, max_tokens=8192)
    overview = extract_json_object(overview_raw)
    overview["is_bilingual"] = is_bilingual
    overview["target_language"] = resolved_target_lang
    overview.setdefault("episode_id", str(metadata.get("episode_id") or ""))

    normalized = normalize_notes_for_ui(overview, metadata=metadata)
    processed_turns = _process_turn_batches(
        raw_turns,
        config=config,
        speaker_map=normalized.get("speaker_map") or {},
        keywords=normalized.get("keywords") or [],
        is_bilingual=is_bilingual,
        target_lang=resolved_target_lang,
        llm_caller=caller,
        verbose=verbose,
    )
    normalized["chapters"] = _assign_turns_to_chapters(
        normalized.get("chapters") or [],
        processed_turns,
        is_bilingual=is_bilingual,
    )
    return normalized


def synthesize_episode(
    episode_dir: Path | str,
    *,
    llm: str = "auto",
    force_bilingual: Optional[bool] = None,
    target_lang: Optional[str] = None,
    max_transcript_chars: int = DEFAULT_MAX_TRANSCRIPT_CHARS,
    out_path: Optional[Path | str] = None,
    prompt_path: Optional[Path] = None,
    config_path: Optional[Path | str] = None,
    llm_caller: Optional[Callable[..., str]] = None,
    ollama_probe: Optional[Callable[[Optional[str]], List[str]]] = None,
    verbose: bool = False,
) -> Dict[str, Any]:
    """Read episode artifacts from `episode_dir`, synthesize notes, and write `notes.json`."""
    ep_dir = Path(episode_dir).expanduser().resolve()
    meta_path = ep_dir / "metadata.json"
    transcript_path = ep_dir / "transcript_raw.json"
    shownotes_path = ep_dir / "shownotes.md"

    if not transcript_path.exists():
        raise SynthesisError(
            f"Missing {transcript_path}. Run transcription first (`podlocal transcribe {ep_dir}`)."
        )

    metadata = json.loads(meta_path.read_text(encoding="utf-8")) if meta_path.exists() else {"episode_id": ep_dir.name}
    shownotes = shownotes_path.read_text(encoding="utf-8") if shownotes_path.exists() else ""
    transcript_raw = json.loads(transcript_path.read_text(encoding="utf-8"))

    notes = synthesize_notes(
        metadata,
        shownotes,
        transcript_raw,
        llm=llm,
        force_bilingual=force_bilingual,
        target_lang=target_lang,
        max_transcript_chars=max_transcript_chars,
        prompt_path=prompt_path,
        config_path=config_path,
        llm_caller=llm_caller,
        ollama_probe=ollama_probe,
        verbose=verbose,
    )

    dest = Path(out_path).expanduser().resolve() if out_path else (ep_dir / "notes.json")
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(notes, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if verbose:
        print(f"[synthesize] Saved {dest}")
    return notes


# ---------------------------------------------------------------------------
# Interactive "Ask This Episode" Grounded Retrieval & Q&A (RAG)
# ---------------------------------------------------------------------------

_EN_TOKEN_RE = re.compile(r"[a-z0-9][a-z0-9_.-]{1,}")
_EN_STOPWORDS = frozenset(
    {
        "the", "and", "for", "that", "this", "with", "from", "what", "why",
        "how", "are", "was", "were", "does", "did", "about", "into", "their",
        "they", "them", "have", "has", "had", "not", "but", "can", "could",
        "would", "should", "will", "just", "than", "then", "also", "very",
        "more", "most", "some", "any", "all", "one", "two", "its", "our",
        "you", "your", "episode", "podcast", "key", "main",
    }
)


def _tokenize_bilingual(text: str) -> List[str]:
    """Tokenize English words and CJK characters/bigrams for bilingual retrieval."""
    raw = str(text or "").lower()
    if not raw.strip():
        return []
    tokens: List[str] = [
        tok for tok in _EN_TOKEN_RE.findall(raw) if tok not in _EN_STOPWORDS
    ]
    cjk_runs = re.findall(r"[\u4e00-\u9fff]+", raw)
    for run in cjk_runs:
        for ch in run:
            tokens.append(ch)
        for idx in range(len(run) - 1):
            tokens.append(run[idx : idx + 2])
    return tokens


def retrieve_episode_context(
    notes: Dict[str, Any],
    query: str,
    *,
    top_k: int = 6,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> List[Dict[str, Any]]:
    """Rank episode turns, highlights, Q&As, and takeaways relevant to `query`.

    Pure stdlib BM25-inspired bilingual scorer (supports English & Chinese queries).
    Returns up to `top_k` context chunks with `kind`, `time`, `start`, `speaker`,
    `snippet`, `translation`, and `score`.
    """
    norm = normalize_notes_for_ui(notes, fallback_transcript=fallback_transcript)
    q_tokens = _tokenize_bilingual(query)
    q_set = set(q_tokens)

    docs: List[Dict[str, Any]] = []

    # 1. Transcript turns (primary timestamped evidence)
    for ch in norm.get("chapters") or []:
        ch_title = str(ch.get("title") or "")
        for turn in ch.get("turns") or []:
            text = str(turn.get("text") or "").strip()
            if not text:
                continue
            tr = str(turn.get("translation") or "").strip() or None
            docs.append(
                {
                    "kind": "turn",
                    "time": str(turn.get("time") or "00:00:00"),
                    "start": float(turn.get("start") or 0.0),
                    "speaker": str(turn.get("speaker") or "Speaker"),
                    "snippet": text,
                    "translation": tr,
                    "searchable": f"{ch_title} {turn.get('speaker', '')} {text} {tr or ''}",
                    "boost": 1.0,
                }
            )

    # 2. Highlights (timestamped verbatim quotes)
    for hl in norm.get("highlights") or []:
        text = str(hl.get("text") or "").strip()
        if not text:
            continue
        tr = str(hl.get("translation") or "").strip() or None
        docs.append(
            {
                "kind": "highlight",
                "time": str(hl.get("time") or "00:00:00"),
                "start": float(hl.get("start") or 0.0),
                "speaker": str(hl.get("speaker") or "Highlight"),
                "snippet": text,
                "translation": tr,
                "searchable": f"{text} {tr or ''}",
                "boost": 1.35,
            }
        )

    # 3. Q&As (high-signal synthesized answers)
    for qa in norm.get("qas") or []:
        q_txt = str(qa.get("question") or "").strip()
        a_txt = str(qa.get("answer") or "").strip()
        if not (q_txt or a_txt):
            continue
        q_zh = str(qa.get("question_zh") or "").strip()
        a_zh = str(qa.get("answer_zh") or "").strip()
        combined = f"{q_txt} — {a_txt}" if q_txt else a_txt
        combined_zh = (f"{q_zh} — {a_zh}" if q_zh else a_zh) or None
        docs.append(
            {
                "kind": "qa",
                "time": "00:00:00",
                "start": 0.0,
                "speaker": "Q&A",
                "snippet": combined,
                "translation": combined_zh,
                "searchable": f"{q_txt} {a_txt} {q_zh} {a_zh}",
                "boost": 1.45,
            }
        )

    # 4. Takeaways
    for tw in norm.get("takeaways") or []:
        text = str(tw.get("text") or "").strip()
        if not text:
            continue
        tr = str(tw.get("translation") or "").strip() or None
        docs.append(
            {
                "kind": "takeaway",
                "time": "00:00:00",
                "start": 0.0,
                "speaker": "Takeaway",
                "snippet": text,
                "translation": tr,
                "searchable": f"{text} {tr or ''}",
                "boost": 1.15,
            }
        )

    if not docs:
        return []

    # Compute document frequencies for IDF weighting
    tokenized_docs = [_tokenize_bilingual(d["searchable"]) for d in docs]
    n_docs = len(docs)
    df: Dict[str, int] = {}
    for toks in tokenized_docs:
        for tok in set(toks):
            df[tok] = df.get(tok, 0) + 1

    import math

    avgdl = sum(len(toks) for toks in tokenized_docs) / max(1, n_docs)
    k1 = 1.5
    b = 0.75
    raw_q_low = (query or "").strip().lower()

    scored: List[Tuple[float, Dict[str, Any]]] = []
    for doc, toks in zip(docs, tokenized_docs):
        if not q_set:
            score = doc["boost"]
        else:
            tf_map: Dict[str, int] = {}
            for tok in toks:
                if tok in q_set:
                    tf_map[tok] = tf_map.get(tok, 0) + 1
            dl = max(1, len(toks))
            score = 0.0
            for tok, tf in tf_map.items():
                idf = math.log(1.0 + (n_docs - df.get(tok, 0) + 0.5) / (df.get(tok, 0) + 0.5))
                denom = tf + k1 * (1.0 - b + b * dl / max(1.0, avgdl))
                score += idf * (tf * (k1 + 1.0)) / max(1e-6, denom)
            # Phrase match bonus
            if raw_q_low and len(raw_q_low) >= 4 and raw_q_low in doc["searchable"].lower():
                score += 4.0
            score *= doc["boost"]

        if score > 0:
            scored.append((score, doc))

    scored.sort(key=lambda pair: pair[0], reverse=True)

    # If no lexical overlap (e.g. broad question like "summarize the core takeaways"),
    # fall back to top highlights + earliest turns so the user still gets grounded citations.
    if not scored:
        fallback_items = [d for d in docs if d["kind"] in ("highlight", "takeaway", "turn")][:top_k]
        scored = [(0.1, d) for d in fallback_items]

    results: List[Dict[str, Any]] = []
    seen_snippets: set[str] = set()
    for score, doc in scored:
        sig = f"{doc['time']}::{doc['snippet'][:80]}"
        if sig in seen_snippets:
            continue
        seen_snippets.add(sig)
        results.append(
            {
                "kind": doc["kind"],
                "time": doc["time"],
                "start": doc["start"],
                "speaker": doc["speaker"],
                "snippet": doc["snippet"],
                "translation": doc["translation"],
                "score": round(float(score), 4),
            }
        )
        if len(results) >= max(1, int(top_k)):
            break
    return results


def _build_grounded_answer(
    question: str,
    contexts: Sequence[Dict[str, Any]],
    notes: Dict[str, Any],
) -> str:
    """Assemble a clean, concise extractive answer with `[HH:MM:SS]` citations."""
    q_is_zh = len(_CJK_RE.findall(question or "")) >= 2
    if not contexts:
        summary_text = str((notes.get("summary") or {}).get("text") or "").strip()
        if summary_text:
            return summary_text
        return "No matching transcript segments were found for this question."

    lines: List[str] = []
    if q_is_zh:
        lines.append("根据本期节目内容与逐字稿定位，最相关的要点如下：")
    else:
        lines.append("Based on this episode's notes and transcript, here are the most relevant points:")

    for item in contexts[:4]:
        ts = item["time"]
        spk = item["speaker"]
        body = (
            item["translation"]
            if (q_is_zh and item.get("translation"))
            else item["snippet"]
        )
        clipped = body if len(body) <= 260 else (body[:257].rstrip() + "...")
        if item["kind"] in ("turn", "highlight"):
            lines.append(f"- [{ts}] **{spk}**: {clipped}")
        else:
            lines.append(f"- **{spk}**: {clipped}")
    return "\n".join(lines)


def ask_episode(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    question: str,
    llm: str = "auto",
    *,
    top_k: int = 6,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
    llm_caller: Optional[Callable[..., str]] = None,
    ollama_probe: Optional[Callable[[Optional[str]], List[str]]] = None,
) -> Dict[str, Any]:
    """Answer a question about a single episode with clickable `[HH:MM:SS]` citations.

    Attempts LLM synthesis if a provider is configured and `llm != "none"`; cleanly
    falls back to grounded extractive retrieval (`mode="grounded"`) when running
    100% offline without an LLM.
    """
    q = str(question or "").strip()
    if not q:
        raise ValueError("Question must be a non-empty string.")

    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    contexts = retrieve_episode_context(norm, q, top_k=top_k)

    # Prefer timestamped turns/highlights for clickable audio citations
    timestamped = [c for c in contexts if c["kind"] in ("turn", "highlight")]
    if not timestamped:
        # Grab top timestamped turns from the episode as fallback citations
        for ch in norm.get("chapters") or []:
            for t in (ch.get("turns") or [])[:2]:
                timestamped.append(
                    {
                        "time": t["time"],
                        "start": t["start"],
                        "speaker": t["speaker"],
                        "snippet": t["text"],
                    }
                )
            if len(timestamped) >= 3:
                break

    citations = [
        {
            "time": str(c["time"]),
            "start": round(float(c["start"]), 3),
            "speaker": str(c["speaker"]),
            "snippet": str(c["snippet"])[:220],
        }
        for c in timestamped[:5]
    ]

    if (llm or "").strip().lower() != "none":
        try:
            config = resolve_llm_config(llm, ollama_probe=ollama_probe)
            caller = llm_caller or call_llm
            ep_title = str(
                (metadata.get("episode") or {}).get("title")
                or metadata.get("title")
                or norm.get("episode_id")
                or "Podcast Episode"
            )
            ctx_lines = [
                f"[{c['time']}] ({c['kind']} / {c['speaker']}): {c['snippet']}"
                + (f"\n  ZH: {c['translation']}" if c.get("translation") else "")
                for c in contexts
            ]
            sys_prompt = (
                "You are PodLocal's episode Q&A assistant. Answer the user's question concisely and "
                "accurately grounded ONLY in the provided episode excerpts. Cite timestamps inline "
                "like [00:14:22] when referencing speakers or quotes. Match the user's language."
            )
            user_prompt = (
                f"Episode: {ep_title}\n"
                f"Summary: {norm['summary'].get('text', '')[:1200]}\n\n"
                f"Retrieved excerpts:\n" + "\n".join(ctx_lines) + "\n\n"
                f"User question: {q}"
            )
            answer_text = caller(config, sys_prompt, user_prompt, temperature=0.2, max_tokens=1024).strip()
            if answer_text:
                return {
                    "answer": answer_text,
                    "citations": citations,
                    "mode": "llm",
                    "provider": f"{config.provider}:{config.model}",
                }
        except SynthesisError:
            pass

    return {
        "answer": _build_grounded_answer(q, contexts, norm),
        "citations": citations,
        "mode": "grounded",
        "provider": None,
    }


def _episode_display_meta(episode: Dict[str, Any]) -> Tuple[str, str, str]:
    meta = episode.get("metadata") if isinstance(episode.get("metadata"), dict) else {}
    ep_block = meta.get("episode") if isinstance(meta.get("episode"), dict) else {}
    pod_block = meta.get("podcast") if isinstance(meta.get("podcast"), dict) else {}
    ep_id = str(
        episode.get("episode_id")
        or meta.get("episode_id")
        or (episode.get("notes") or {}).get("episode_id")
        or "episode"
    )
    ep_title = str(ep_block.get("title") or meta.get("title") or ep_id).strip()
    pod_name = str(pod_block.get("title") or pod_block.get("name") or meta.get("podcast_name") or "").strip()
    return ep_id, ep_title, pod_name


def retrieve_library_context(
    episodes: Sequence[Dict[str, Any]],
    query: str,
    *,
    top_k: int = 8,
    max_per_episode: int = 3,
) -> List[Dict[str, Any]]:
    """Rank relevant moments across an entire podcast library using corpus-wide bilingual BM25.

    Each element in `episodes` should be a dict with `episode_id`, `metadata`, `notes`,
    and optional `fallback_transcript` / `raw_turns`. Returns up to `top_k` context chunks
    carrying `episode_id`, `episode_title`, `podcast_name`, `kind`, `time`, `start`,
    `speaker`, `snippet`, `translation`, and `score`.
    """
    q_tokens = _tokenize_bilingual(query)
    q_set = set(q_tokens)
    docs: List[Dict[str, Any]] = []

    for ep in episodes:
        if not isinstance(ep, dict):
            continue
        ep_id, ep_title, pod_name = _episode_display_meta(ep)
        raw_notes = ep.get("notes") if isinstance(ep.get("notes"), dict) else {}
        fallback_t = ep.get("fallback_transcript") or ep.get("raw_turns")
        norm = normalize_notes_for_ui(raw_notes, metadata=ep.get("metadata"), fallback_transcript=fallback_t)
        header_ctx = f"{ep_title} {pod_name}"

        for ch in norm.get("chapters") or []:
            ch_title = str(ch.get("title") or "")
            for turn in ch.get("turns") or []:
                text = str(turn.get("text") or "").strip()
                if not text:
                    continue
                tr = str(turn.get("translation") or "").strip() or None
                docs.append(
                    {
                        "episode_id": ep_id,
                        "episode_title": ep_title,
                        "podcast_name": pod_name,
                        "kind": "turn",
                        "time": str(turn.get("time") or "00:00:00"),
                        "start": float(turn.get("start") or 0.0),
                        "speaker": str(turn.get("speaker") or "Speaker"),
                        "snippet": text,
                        "translation": tr,
                        "searchable": f"{header_ctx} {ch_title} {turn.get('speaker', '')} {text} {tr or ''}",
                        "boost": 1.0,
                    }
                )

        for hl in norm.get("highlights") or []:
            text = str(hl.get("text") or "").strip()
            if not text:
                continue
            tr = str(hl.get("translation") or "").strip() or None
            docs.append(
                {
                    "episode_id": ep_id,
                    "episode_title": ep_title,
                    "podcast_name": pod_name,
                    "kind": "highlight",
                    "time": str(hl.get("time") or "00:00:00"),
                    "start": float(hl.get("start") or 0.0),
                    "speaker": str(hl.get("speaker") or "Highlight"),
                    "snippet": text,
                    "translation": tr,
                    "searchable": f"{header_ctx} {text} {tr or ''}",
                    "boost": 1.35,
                }
            )

        for qa in norm.get("qas") or []:
            q_txt = str(qa.get("question") or "").strip()
            a_txt = str(qa.get("answer") or "").strip()
            if not (q_txt or a_txt):
                continue
            q_zh = str(qa.get("question_zh") or "").strip()
            a_zh = str(qa.get("answer_zh") or "").strip()
            combined = f"{q_txt} — {a_txt}" if q_txt else a_txt
            combined_zh = (f"{q_zh} — {a_zh}" if q_zh else a_zh) or None
            docs.append(
                {
                    "episode_id": ep_id,
                    "episode_title": ep_title,
                    "podcast_name": pod_name,
                    "kind": "qa",
                    "time": "00:00:00",
                    "start": 0.0,
                    "speaker": "Q&A",
                    "snippet": combined,
                    "translation": combined_zh,
                    "searchable": f"{header_ctx} {q_txt} {a_txt} {q_zh} {a_zh}",
                    "boost": 1.4,
                }
            )

        for tw in norm.get("takeaways") or []:
            text = str(tw.get("text") or "").strip()
            if not text:
                continue
            tr = str(tw.get("translation") or "").strip() or None
            docs.append(
                {
                    "episode_id": ep_id,
                    "episode_title": ep_title,
                    "podcast_name": pod_name,
                    "kind": "takeaway",
                    "time": "00:00:00",
                    "start": 0.0,
                    "speaker": "Takeaway",
                    "snippet": text,
                    "translation": tr,
                    "searchable": f"{header_ctx} {text} {tr or ''}",
                    "boost": 1.15,
                }
            )

    if not docs:
        return []

    tokenized_docs = [_tokenize_bilingual(d["searchable"]) for d in docs]
    n_docs = len(docs)
    df: Dict[str, int] = {}
    for toks in tokenized_docs:
        for tok in set(toks):
            df[tok] = df.get(tok, 0) + 1

    import math

    avgdl = sum(len(toks) for toks in tokenized_docs) / max(1, n_docs)
    k1 = 1.5
    b = 0.75
    raw_q_low = (query or "").strip().lower()

    scored: List[Tuple[float, Dict[str, Any]]] = []
    for doc, toks in zip(docs, tokenized_docs):
        if not q_set:
            score = doc["boost"]
        else:
            tf_map: Dict[str, int] = {}
            for tok in toks:
                if tok in q_set:
                    tf_map[tok] = tf_map.get(tok, 0) + 1
            dl = max(1, len(toks))
            score = 0.0
            for tok, tf in tf_map.items():
                idf = math.log(1.0 + (n_docs - df.get(tok, 0) + 0.5) / (df.get(tok, 0) + 0.5))
                denom = tf + k1 * (1.0 - b + b * dl / max(1.0, avgdl))
                score += idf * (tf * (k1 + 1.0)) / max(1e-6, denom)
            if raw_q_low and len(raw_q_low) >= 4 and raw_q_low in doc["searchable"].lower():
                score += 4.0
            score *= doc["boost"]
        if score > 0:
            scored.append((score, doc))

    scored.sort(key=lambda pair: pair[0], reverse=True)

    if not scored:
        fallback_items = [d for d in docs if d["kind"] in ("highlight", "takeaway", "turn")][:top_k]
        scored = [(0.1, d) for d in fallback_items]

    # Gentle per-episode cap when multiple episodes matched so cross-episode answers synthesize broadly
    matched_ep_ids = {doc["episode_id"] for _, doc in scored}
    enforce_cap = len(matched_ep_ids) > 1 and max_per_episode > 0

    results: List[Dict[str, Any]] = []
    per_ep_counts: Dict[str, int] = {}
    seen_snippets: set[str] = set()
    overflow: List[Tuple[float, Dict[str, Any]]] = []

    for score, doc in scored:
        sig = f"{doc['episode_id']}::{doc['time']}::{doc['snippet'][:80]}"
        if sig in seen_snippets:
            continue
        seen_snippets.add(sig)
        if enforce_cap and per_ep_counts.get(doc["episode_id"], 0) >= max_per_episode:
            overflow.append((score, doc))
            continue
        per_ep_counts[doc["episode_id"]] = per_ep_counts.get(doc["episode_id"], 0) + 1
        results.append(
            {
                "episode_id": doc["episode_id"],
                "episode_title": doc["episode_title"],
                "podcast_name": doc["podcast_name"],
                "kind": doc["kind"],
                "time": doc["time"],
                "start": doc["start"],
                "speaker": doc["speaker"],
                "snippet": doc["snippet"],
                "translation": doc["translation"],
                "score": round(float(score), 4),
            }
        )
        if len(results) >= max(1, int(top_k)):
            break

    if len(results) < max(1, int(top_k)) and overflow:
        for score, doc in overflow:
            results.append(
                {
                    "episode_id": doc["episode_id"],
                    "episode_title": doc["episode_title"],
                    "podcast_name": doc["podcast_name"],
                    "kind": doc["kind"],
                    "time": doc["time"],
                    "start": doc["start"],
                    "speaker": doc["speaker"],
                    "snippet": doc["snippet"],
                    "translation": doc["translation"],
                    "score": round(float(score), 4),
                }
            )
            if len(results) >= max(1, int(top_k)):
                break

    return results


def _build_grounded_library_answer(
    question: str,
    contexts: Sequence[Dict[str, Any]],
    episodes_searched: int,
) -> str:
    """Assemble a concise cross-episode extractive answer citing episode titles and timestamps."""
    q_is_zh = len(_CJK_RE.findall(question or "")) >= 2
    if not contexts:
        return (
            "在播客库中未找到与该问题直接匹配的片段。"
            if q_is_zh
            else "No matching segments were found across your podcast library for this question."
        )

    matched_eps = len({c["episode_id"] for c in contexts})
    lines: List[str] = []
    if q_is_zh:
        lines.append(
            f"在播客库的 {episodes_searched} 期节目中检索到来自 {matched_eps} 期节目的最相关依据："
        )
    else:
        lines.append(
            f"Across {episodes_searched} episode(s) in your library, here are the most relevant points (spanning {matched_eps} episode(s)):"
        )

    for item in contexts[:5]:
        ts = item["time"]
        spk = item["speaker"]
        ep_title = item["episode_title"]
        short_title = ep_title if len(ep_title) <= 44 else (ep_title[:41].rstrip() + "…")
        body = (
            item["translation"]
            if (q_is_zh and item.get("translation"))
            else item["snippet"]
        )
        clipped = body if len(body) <= 240 else (body[:237].rstrip() + "...")
        if item["kind"] in ("turn", "highlight"):
            lines.append(f"- **{short_title}** [{ts}] ({spk}): {clipped}")
        else:
            lines.append(f"- **{short_title}** ({spk}): {clipped}")
    return "\n".join(lines)


def ask_library(
    episodes: Sequence[Dict[str, Any]],
    question: str,
    llm: str = "auto",
    *,
    top_k: int = 8,
    max_per_episode: int = 3,
    llm_caller: Optional[Callable[..., str]] = None,
    ollama_probe: Optional[Callable[[Optional[str]], List[str]]] = None,
) -> Dict[str, Any]:
    """Answer a question across an entire library of podcast episodes with clickable citations."""
    q = str(question or "").strip()
    if not q:
        raise ValueError("Question must be a non-empty string.")

    ep_list = [e for e in episodes if isinstance(e, dict)]
    if not ep_list:
        return {
            "answer": "Your podcast library is currently empty. Add or process an episode first.",
            "citations": [],
            "mode": "grounded",
            "provider": None,
            "scope": "library",
            "episodes_searched": 0,
        }

    contexts = retrieve_library_context(
        ep_list,
        q,
        top_k=top_k,
        max_per_episode=max_per_episode,
    )

    timestamped = [c for c in contexts if c["kind"] in ("turn", "highlight")]
    citation_pool = timestamped if timestamped else contexts
    citations = [
        {
            "episode_id": str(c["episode_id"]),
            "episode_title": str(c["episode_title"]),
            "podcast_name": str(c.get("podcast_name") or ""),
            "time": str(c["time"]),
            "start": round(float(c["start"]), 3),
            "speaker": str(c["speaker"]),
            "snippet": str(c["snippet"])[:220],
        }
        for c in citation_pool[:6]
    ]

    if (llm or "").strip().lower() != "none":
        try:
            config = resolve_llm_config(llm, ollama_probe=ollama_probe)
            caller = llm_caller or call_llm
            ctx_lines = [
                f"[{c['episode_title']} · {c['time']}] ({c['kind']} / {c['speaker']}): {c['snippet']}"
                + (f"\n  ZH: {c['translation']}" if c.get("translation") else "")
                for c in contexts
            ]
            sys_prompt = (
                "You are PodLocal's cross-episode podcast library assistant. Synthesize a concise, "
                "accurate answer grounded ONLY in the retrieved excerpts across multiple episodes. "
                "Always name the episode and cite timestamps like [00:14:22] when referencing quotes. "
                "Match the user's language."
            )
            user_prompt = (
                f"Episodes searched: {len(ep_list)}\n\n"
                f"Retrieved excerpts across library:\n" + "\n".join(ctx_lines) + "\n\n"
                f"User question: {q}"
            )
            answer_text = caller(config, sys_prompt, user_prompt, temperature=0.2, max_tokens=1200).strip()
            if answer_text:
                return {
                    "answer": answer_text,
                    "citations": citations,
                    "mode": "llm",
                    "provider": f"{config.provider}:{config.model}",
                    "scope": "library",
                    "episodes_searched": len(ep_list),
                }
        except SynthesisError:
            pass

    return {
        "answer": _build_grounded_library_answer(q, contexts, len(ep_list)),
        "citations": citations,
        "mode": "grounded",
        "provider": None,
        "scope": "library",
        "episodes_searched": len(ep_list),
    }

