<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — Open-Source Local Podwise Alternative on Apple Silicon" width="100%" />

# PodLocal

**Open-source, local-first Podwise alternative — turn any podcast into an interactive bilingual Web Reader, mindmaps & searchable transcripts on Apple Silicon in ~45 seconds with zero transcription API keys.**

[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: Apple Silicon](https://img.shields.io/badge/Apple_Silicon-macOS_M1--M5-111827?style=flat-square&logo=apple&logoColor=white)](#requirements)
[![Engine: MLX + CoreML](https://img.shields.io/badge/Local_AI-MLX_%2B_CoreML-7C3AED?style=flat-square)](#local-apple-silicon-performance)
[![LLM: Ollama / OpenAI / Claude / Agent Skill](https://img.shields.io/badge/Synthesis-Ollama_%C2%B7_OpenAI_%C2%B7_Claude_%C2%B7_Agent_Skill-0EA5E9?style=flat-square)](#three-ways-to-use-podlocal)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)

**English** | [简体中文](./README_CN.md)

<h3><a href="https://jinghaozhao.github.io/podlocal/">🚀 Try Live Interactive Demo (Zero Install) →</a></h3>

</div>

---

**PodLocal** gives you the complete **Podwise** experience — **100% locally on your Mac**, with **zero monthly subscriptions**, **zero cloud transcription APIs**, and **zero vendor lock-in**.

Drop any **Xiaoyuzhou (小宇宙)**, **Apple Podcasts**, **Spotify**, **YouTube**, **RSS**, or local audio file to get:
- **Interactive Local Web Reader** (`podlocal ui`) — sticky synced audio player, click-to-seek timestamps, Light & Dark modes, `⌘K` cross-episode full-text search, and Podwise's signature EN↔ZH `purple_bg` bilingual toggle
- **Full Podwise Note Suite** — **Summary**, **Takeaways**, **Q&A**, **Keywords Glossary**, **Timestamped Highlights**, **Interactive 2-Level Mindmap**, and **Chaptered Speaker-Diarized Transcript**
- **Export Anywhere** — **Obsidian** (YAML frontmatter + callouts + `[[wiki-links]]`), **Notion** (Notion MCP or direct REST API), **SRT / VTT** bilingual subtitles, and **Standalone Offline HTML**

## Interactive Web Reader Preview

> **[Launch the Live Interactive Demo →](https://jinghaozhao.github.io/podlocal/)** *(zero install — try click-to-seek audio, EN↔ZH `purple_bg` toggle, collapsible Mindmap, `⌘K` search, and 1-click Obsidian/Notion/SRT export right in your browser!)*

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal Interactive Web Reader — Light Mode with Synced Audio Player and Bilingual purple_bg Summary" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal Interactive Web Reader — Dark Mode with Interactive 2-Level Mindmap and Cross-Episode Search" width="100%" />
</div>

---

## Three Ways to Use PodLocal

### 1. Instant 2-Second Local Demo
Preview the full interactive Web Reader immediately with zero model downloads:
```bash
podlocal ui --demo
```

### 2. One-Command Standalone CLI (No AI Agent Required)
Ingest, diarize, transcribe locally (~75× RT), synthesize with **Ollama / OpenAI-compatible / Anthropic**, and export everywhere:
```bash
podlocal run "https://www.xiaoyuzhoufm.com/episode/..." \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html
```

### 3. Native AI Agent Skill (Zero Extra LLM API Key)
Use your existing coding agent (**Antigravity**, **Claude Code**, **Codex**, or **Cursor**) to run synthesis & Notion MCP sync with zero LLM API keys:
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## Why PodLocal? vs. Podwise, Snipd & Cloud Tools

| Capability | **PodLocal (Open Source)** | Podwise (SaaS) | Snipd / Castmagic | DIY Whisper Scripts |
|---|---|---|---|---|
| **Cost** | **$0 (MIT License)** | $15–$20 / month | $10–$39 / month | Paid ASR + LLM API bills |
| **Speed (56-min episode)** | **~42–45s (~75× RT)** on M5 Pro | Upload + cloud queue | Cloud processing wait | Upload + API polling |
| **Audio Privacy** | **100% on-device** — never uploaded | Cloud servers | Cloud servers | 3rd-party API servers |
| **ASR Keys / `HF_TOKEN`** | **Zero** ASR keys, **zero** `HF_TOKEN` | Subscription account | Subscription account | OpenAI key + gated `HF_TOKEN` |
| **Interactive Web Reader** | Built-in zero-dep **Light/Dark SPA** + synced audio + `⌘K` search | Web/mobile app | Mobile app | None (raw `.txt`) |
| **EN ↔ ZH Bilingual** | Built-in Podwise **`purple_bg`** across all 7 sections & turns | Paid tier | Limited | Manual prompts |
| **Export Ownership** | **Obsidian**, **Notion** (MCP/REST), **SRT/VTT**, **HTML**, **JSON** | Notion / Readwise | Readwise / Notion | Plain text only |
| **LLM Flexibility** | **Ollama** (local), **OpenAI/DeepSeek/LM Studio**, **Anthropic**, or **Agent Skill** | Closed cloud LLM | Closed cloud LLM | Hardcoded 1 provider |
| **Platform Support** | **小宇宙**, **Apple Podcasts**, **Spotify**, **YouTube**, **RSS**, local audio | Major feeds | Major feeds | Manual MP3 only |

---

## Local Apple Silicon Performance

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon Benchmark — 56 minutes of audio processed in ~42–45 seconds" width="100%" />
</div>

- **Speaker Diarization**: [`Senko`](https://github.com/narcotic-sh/senko) CoreML Pyannote VAD + CAM++ embeddings on Apple Neural Engine — **zero `HF_TOKEN`**, handles intro/outro BGM cleanly (`6.13s` for 55:57 audio, ~548× RT; automatic pure-MLX Sortformer v2.1 fallback included).
- **Speech Recognition (ASR)**: [`mlx-community/Qwen3-ASR-1.7B-8bit`](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) via `mlx-audio` — turn-aware batched decoding that excels at Mandarin, English, and mid-sentence ZH–EN code-switching (`35.91s` for 234 turns / 20,940 chars, ~93× RT).
- **Zero-Dependency Exporters & Web UI**: Pure Python stdlib (`ThreadingHTTPServer` with HTTP `Range` audio streaming, Obsidian/SRT/VTT/HTML/Notion exporters) — zero Node/npm build steps and zero external frontend CDNs.

---

## Quick Install

### Prerequisites
- **macOS on Apple Silicon** (M1 / M2 / M3 / M4 / M5; 16 GB+ unified memory recommended)
- **Python 3.11–3.13** (managed automatically via [`uv`](https://docs.astral.sh/uv/getting-started/installation/))

### Install PodLocal

```bash
git clone https://github.com/JinghaoZhao/podlocal.git
cd podlocal

# Install uv via Homebrew (or see https://docs.astral.sh/uv/getting-started/installation/)
command -v uv >/dev/null || brew install uv

uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -e .

# Optional: enable YouTube URL ingestion
uv pip install --python .venv/bin/python ".[youtube]"
```

*(First transcription downloads the open `Qwen3-ASR-1.7B-8bit` MLX weights (~2 GB) and Senko CoreML weights automatically — **no HuggingFace token required**.)*

### Launch Immediately

```bash
# 1. Try the interactive Web Reader right away (no model downloads needed)
.venv/bin/podlocal ui --demo

# 2. Process any podcast end-to-end with local Ollama + export to Obsidian, Notion & SRT
.venv/bin/podlocal run "https://www.xiaoyuzhoufm.com/episode/..." \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html

# 3. Browse & search your entire local podcast library in the browser
.venv/bin/podlocal ui
```

### Install as an AI Agent Skill (Optional)

```bash
# Universal (skills.sh CLI — Antigravity, Claude Code, Codex, Cursor, etc.)
npx skills add JinghaoZhao/podlocal -g

# Or target a specific agent directly:
npx skills add JinghaoZhao/podlocal -g -a antigravity
npx skills add JinghaoZhao/podlocal -g -a claude-code
npx skills add JinghaoZhao/podlocal -g -a codex
npx skills add JinghaoZhao/podlocal -g -a cursor
```

---

## CLI Reference

```bash
# Full end-to-end pipeline (ingest → diarize+ASR → synthesize → export)
podlocal run "<URL_OR_AUDIO>" \
  --llm auto \
  --export obsidian,notion-md,srt,vtt,html \
  --backend senko

# Stage-by-stage commands
podlocal ingest "<URL_OR_AUDIO>"
podlocal transcribe episodes/<episode_id> [--backend senko|sortformer]
podlocal synthesize episodes/<episode_id> --llm ollama:qwen3:8b   # or openai:gpt-4.1-mini / anthropic:claude-sonnet-4-5
podlocal export episodes/<episode_id> --format obsidian|notion-md|srt|vtt|html|all

# Launch local Web UI
podlocal ui [--host 127.0.0.1] [--port 8765] [--episodes-dir episodes] [--demo] [--no-open]
```

**Supported Synthesis Providers (`--llm`):**
- **`auto`**: Auto-detects a running local Ollama instance (`OLLAMA_HOST`, default `http://localhost:11434`), then `OPENAI_API_KEY`, then `ANTHROPIC_API_KEY`.
- **`ollama:<model>`**: 100% local synthesis (e.g., `ollama:qwen3:8b`, `ollama:llama3.2`).
- **`openai:<model>`**: Works with OpenAI, DeepSeek, OpenRouter, LM Studio, vLLM, or MLX-LM Server (`OPENAI_API_KEY` + optional `OPENAI_BASE_URL`).
- **`anthropic:<model>`**: Direct Anthropic Messages API (`ANTHROPIC_API_KEY`).
- **Agent Mode**: Skip `--llm` and let Claude Code / Antigravity / Codex synthesize `notes.json` using `prompts/podwise_synthesis.md`.

---

## Export Formats

| Format | Flag / Endpoint | Highlights |
|---|---|---|
| **Obsidian Vault** | `--export obsidian` | Rich YAML frontmatter (`title`, `podcast`, `speakers`, `tags`, `bilingual`), `> [!summary]` / `> [!tip]` / `> [!quote]` callouts, `[[keyword]]` glossary table, nested bullet Mindmap, timestamped bilingual turns |
| **Notion (MCP & REST)** | `--export notion-md` | Exact Podwise Notion-flavored Markdown (`purple_bg`, `<audio>`, `<toggle>`, `<callout>`, KaTeX `$` & XML `<` escaping, `≤9,000`-char chunks) + optional direct Notion REST API sync (`NOTION_TOKEN` + `NOTION_DATABASE_ID`) |
| **Subtitles (SRT / VTT)** | `--export srt,vtt` | Clean SubRip & WebVTT cues with `[Speaker]` prefixes and 2nd-line bilingual subtitles |
| **Standalone HTML** | `--export html` | Single-file offline PodLocal reader with Light/Dark mode, EN/Bilingual/ZH switcher, collapsible Mindmap — zero external CDNs |

---

## Architecture

```text
Podcast URL / Audio File (小宇宙 · Apple Podcasts · Spotify · YouTube · RSS · Local)
  │
  ├─ Stage 1: Ingest (stdlib Python)
  │    └─ episodes/<id>/{metadata.json, shownotes.md, audio.<ext>}
  │
  ├─ Stage 2: Local Diarization + ASR (Apple Silicon CoreML + MLX, ~75× RT)
  │    ├─ macOS afconvert (or ffmpeg) ──▶ 16 kHz mono WAV
  │    ├─ Senko CoreML VAD + CAM++    ──▶ diarization.json (Sortformer auto-fallback)
  │    └─ mlx-audio Qwen3-ASR-1.7B    ──▶ transcript_raw.{json,md}
  │
  ├─ Stage 3: Synthesis & EN↔ZH Translation (Ollama / OpenAI / Anthropic / AI Agent)
  │    └─ synthesize.py or prompts/podwise_synthesis.md ──▶ notes.json
  │
  └─ Stage 4: Read & Export Anywhere (zero extra deps)
       ├─ Interactive Web Reader (podlocal ui — synced audio, ⌘K search, Light/Dark)
       ├─ Obsidian (.md) · SRT / VTT · Standalone HTML
       └─ Notion MCP (≤9,000-char chunked Markdown) or Direct Notion REST API
```

---

## Testing

```bash
PYTHONPATH=src .venv/bin/python -m unittest discover -s tests -v
PYTHONPATH=src .venv/bin/python -m podcast_pipeline.render_notion_md --self-test
```

---

## Requirements

- **macOS on Apple Silicon** (M1 / M2 / M3 / M4 / M5; 16 GB+ unified memory recommended)
- **Python 3.11–3.13**
- **Optional**: Local [Ollama](https://ollama.com/) (for 100% offline LLM synthesis), OpenAI/Anthropic API key, or an AI Agent with Notion MCP

---

## Sister Project

Looking for a **lightweight, pure Notion-MCP Agent Skill** without the Web UI or multi-format CLI? Check out our sister repository: **[podcast-to-notion-skill](https://github.com/JinghaoZhao/podcast-to-notion-skill)**.

---

## License

[MIT](./LICENSE) — if PodLocal saved you a $20/month podcast subscription, consider giving the repo a ⭐!
