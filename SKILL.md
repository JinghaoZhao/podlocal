---
name: podlocal
description: >-
  Open-source local-first Podwise alternative on Apple Silicon. Use when the
  user shares a podcast link (Xiaoyuzhou, Apple Podcasts, RSS, Spotify, YouTube)
  or local audio file and wants fast local speaker-diarized transcription
  (Senko CoreML + MLX Qwen3-ASR, zero external ASR APIs), EN-ZH bilingual
  Podwise-style structured notes (Summary, Takeaways, Q&A, Keywords, Highlights,
  2-level Mindmap, chaptered Transcript), interactive Web Reader preview, or
  exports to Obsidian, Notion (MCP or REST API), SRT/VTT subtitles, and
  standalone HTML.
license: MIT
compatibility: macOS Apple Silicon (MLX + CoreML) or Linux/Windows/Docker (faster-whisper), Python 3.12+, Optional Ollama / Notion MCP
---

# PodLocal — Open-Source Local Podwise Skill & CLI

Run a complete, local-first podcast knowledge pipeline on Apple Silicon Macs with zero cloud transcription API keys and zero HuggingFace tokens:

```text
Podcast URL / Audio
  ─▶ 1. Ingest metadata, shownotes & audio (stdlib Python)
  ─▶ 2. Diarize & transcribe locally (Senko CoreML + MLX Qwen3-ASR, ~75× RT)
  ─▶ 3. Proofread, translate (EN→ZH when applicable) & synthesize notes (Agent OR Ollama/OpenAI/Anthropic)
  ─▶ 4. Export to Obsidian, Notion (MCP/REST), SRT/VTT, Standalone HTML, or Interactive Web Reader
```

All commands below run from the skill root directory (`SKILL_DIR`).

---

## Prerequisites & First-Time Setup

### 1. Local Python 3.12 Environment (Zero Sudo)
If `.venv/` does not exist inside `SKILL_DIR`, install `uv` (via Homebrew on macOS, or see [Astral's uv installation guide](https://docs.astral.sh/uv/getting-started/installation/)) and bootstrap the environment once:

```bash
cd "<SKILL_DIR>"
command -v uv >/dev/null || brew install uv
uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -e .
```

*(Optional: for YouTube URLs, also run `uv pip install --python .venv/bin/python ".[youtube]"`.)*

### 2. Optional Notion MCP Configuration (`config/notion.json`)
Only required when syncing directly to Notion via Notion MCP:
- Check whether `<SKILL_DIR>/config/notion.json` exists; if not, copy [`config/notion.example.json`](./config/notion.example.json) to `config/notion.json` (gitignored) and populate `database_name`, `database_id`, `data_source_id`, and `data_source_url` (or discover the user's Notion podcast database via `notion-search` + `notion-fetch`).

---

## Step-by-Step Execution Runbook

### Quickest End-to-End CLI (Standalone with Local Ollama / LLM)
If the user wants fully automated standalone execution (or exports to Obsidian/SRT/VTT/HTML):

```bash
cd "<SKILL_DIR>"
.venv/bin/podlocal run "<PODCAST_URL_OR_LOCAL_AUDIO>" \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html
```

Or launch the built-in zero-dependency **Interactive Web Reader**:

```bash
.venv/bin/podlocal ui --demo          # Instant preview with built-in bilingual demo
.venv/bin/podlocal ui                 # Browse & search your local episodes/ library
```

---

### Stage-by-Stage Agent Workflow (Zero External LLM API Needed)

#### Stage 1: Ingest Metadata, Shownotes & Audio
```bash
cd "<SKILL_DIR>"
.venv/bin/podlocal ingest "<PODCAST_URL_OR_LOCAL_AUDIO>"
```
Outputs `episodes/<episode_id>/{metadata.json, shownotes.md, audio.<ext>}`.

#### Stage 2: Local Speaker Diarization & ASR (Apple Silicon MLX + CoreML)
```bash
cd "<SKILL_DIR>"
.venv/bin/podlocal transcribe "episodes/<episode_id>"
```
*(Tip: use `--backend sortformer` as an alternative pure-MLX diarizer for ≤4-speaker interviews. Senko automatically falls back to Sortformer if needed.)*

Outputs `episodes/<episode_id>/{audio_16k.wav, diarization.json, transcript_raw.json, transcript_raw.md}`.

#### Stage 3: Proofreading, EN→ZH Bilingual Translation & Synthesis
Either run `.venv/bin/podlocal synthesize "episodes/<episode_id>" --llm auto` OR author `episodes/<episode_id>/notes.json` directly as the active AI agent following [`prompts/podwise_synthesis.md`](./prompts/podwise_synthesis.md):
1. **Language Mode**: `"is_bilingual": false` for Mandarin episodes; `"is_bilingual": true` for English/bilingual episodes (paired Simplified Chinese rendered in Podwise's signature `purple_bg` style).
2. **Real Speaker Names**: Map `Speaker 1`/`Speaker 2` to real host/guest names using `shownotes.md` and opening introductions.
3. **Lossless Proofreading**: Fix homophones, brand names, and jargon using `shownotes.md` without summarizing away or dropping turns.
4. **Structured Sections**: `summary` (1–3 paragraphs), `takeaways` (8–12 bullets), `qas` (10–18 pairs), `keywords` (10–25 glossary terms), `highlights` (8–15 verbatim timestamped quotes), `mindmap` (2–5 Parts → Chapters → bullets, max 2 toggle levels), and `chapters` (6–15 chapters with summaries and full chronological `turns[]`).

#### Stage 4: Export Anywhere (Obsidian, Notion Markdown, SRT/VTT, HTML)
```bash
cd "<SKILL_DIR>"
.venv/bin/podlocal export "episodes/<episode_id>" --format all
```
Or render Notion MCP upload chunks (`<= 9,000` chars each, KaTeX `$` & XML `<` escaped):
```bash
.venv/bin/python -m podcast_pipeline.render_notion_md \
  --metadata "episodes/<episode_id>/metadata.json" \
  --notes "episodes/<episode_id>/notes.json" \
  --out-dir "episodes/<episode_id>"
```

#### Stage 5 (Optional): Sync to Notion via Notion MCP
1. Fetch `notion://docs/notion-flavored-markdown-spec` via `notion-fetch` and deduplicate via `notion-search`.
2. Call `notion-create-pages` (`allow_async: false`) with `parent`, `icon`, `mcp_safe_properties`, and `chunk_01_main.md`.
3. Append remaining `notion_chunks/*.md` sequentially via `notion-update-page` (`insert_content`, `position: {"type": "end"}`).
4. Verify the live Notion page via `notion-fetch`.

---

## Validation & Self-Tests

```bash
cd "<SKILL_DIR>"
.venv/bin/python -m unittest discover -s tests -v
.venv/bin/python -m podcast_pipeline.render_notion_md --self-test
```
