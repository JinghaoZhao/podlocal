<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — Open-Source Local Podwise Alternative" width="100%" />

# PodLocal

**Open-source, local-first Podwise alternative — turn any podcast into an interactive bilingual Web Reader, mindmaps, cited episode Q&A & searchable transcripts on Apple Silicon (~75× RT MLX) or Linux/Windows/Docker (`faster-whisper`) with zero transcription API keys.**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: Apple Silicon + Docker](https://img.shields.io/badge/Platform-Apple_Silicon_MLX_%C2%B7_Linux%2FWin_Docker-111827?style=flat-square&logo=docker&logoColor=white)](#quick-install)
[![Engine: MLX + CoreML + faster-whisper](https://img.shields.io/badge/Local_ASR-MLX_%2B_CoreML_%C2%B7_faster--whisper-7C3AED?style=flat-square)](#local-apple-silicon-performance)
[![LLM: Ollama / OpenAI / Claude / Agent Skill](https://img.shields.io/badge/Synthesis-Ollama_%C2%B7_OpenAI_%C2%B7_Claude_%C2%B7_Agent_Skill-0EA5E9?style=flat-square)](#four-ways-to-use-podlocal)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)

**English** | [简体中文](./README_CN.md)

<h3><a href="https://zhaojinghao.com/podlocal/">🚀 Try Live Interactive Demo (Zero Install — Try "Ask Episode" Live!) →</a></h3>

</div>

---

**PodLocal** gives you the complete **Podwise** experience — **100% self-hosted and local**, with **zero monthly subscriptions**, **zero cloud transcription APIs**, and **zero vendor lock-in**.

- **Runs Everywhere (`v0.3.0`)**: Blazing **~75× real-time** on Apple Silicon (**Senko CoreML + MLX `Qwen3-ASR`**) **AND** cross-platform on **Linux / Windows / NAS / NVIDIA CUDA** via **`docker compose up`** (`--profile ollama` for 100% offline LLM) + **`faster-whisper`**.
- **Ask This Episode (`⌘J`) & Ask Your Library (`⌘⇧J` / `podlocal ask`)**: Chat with a single episode **or across your entire podcast archive** grounded in timestamped transcripts — clicking any **`[MM:SS]`** citation pill switches episodes and jumps the audio player straight to that exact moment.
- **RSS Auto-Watch & OPML Import**: Import subscriptions from Apple Podcasts / Overcast / Pocket Casts (`podlocal feed import subscriptions.opml`) and run `podlocal watch` (or manage feeds in the Web UI) for set-and-forget automation.
- **Export Anywhere**: **Obsidian** (YAML frontmatter + callouts + `[[wiki-links]]`), **Notion** (Notion MCP or direct REST API), **SRT / VTT** bilingual subtitles, and **Standalone Offline HTML**.

## Interactive Web Reader Preview

> **[Launch the Live Interactive Demo →](https://zhaojinghao.com/podlocal/)** *(zero install — try **Ask This Episode (`⌘J`)** with clickable `[MM:SS]` citations, synced audio, EN↔ZH `purple_bg` toggle, collapsible Mindmap, `⌘K` search, and 1-click Obsidian/Notion/SRT export right in your browser!)*

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal Interactive Web Reader — Light Mode with Synced Audio Player and Bilingual purple_bg Summary" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode (⌘J) — Grounded Podcast Q&A with Clickable Timestamp Audio Citations" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal Interactive Web Reader — Dark Mode with Interactive 2-Level Mindmap and Cross-Episode Search" width="100%" />
</div>

---

## Four Ways to Use PodLocal

### 1. Self-Hosted Docker (Linux / Windows / NAS / NVIDIA GPU)
Zero-clone 1-liner using the prebuilt multi-arch (`amd64`/`arm64`) GHCR image:
```bash
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest
```
Or spin up Docker Compose with an optional 100% offline local Ollama sidecar:
```bash
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
# Open http://localhost:8765
```

### 2. Instant 2-Second Zero-Clone Try (`uvx`)
Launch the full interactive Web Reader locally with **zero `git clone` and zero venv setup**:
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```
*(Already cloned? Just run `podlocal ui --demo`.)*

### 3. One-Command Standalone CLI + RSS Auto-Watch
Process any single episode or subscribe to your podcast feeds automatically:
```bash
# Single episode (Apple Silicon MLX or cross-platform faster-whisper)
podlocal run "https://www.xiaoyuzhoufm.com/episode/..." \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html

# Set-and-forget RSS / OPML automation
podlocal feed import subscriptions.opml
podlocal watch --once --llm ollama:qwen3:8b --export obsidian,srt

# Ask a grounded question across your entire podcast library (CLI RAG)
podlocal ask "What did guests say about local inference vs cloud APIs?" --llm ollama:qwen3:8b
```

### 4. Native AI Agent Skill (Zero Extra LLM API Key)
Use **Antigravity**, **Claude Code**, **Codex**, or **Cursor** to synthesize notes & sync directly to Notion MCP:
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## Why PodLocal? vs. Podwise, Snipd & Cloud Tools

| Capability | **PodLocal (Open Source)** | Podwise (SaaS) | Snipd / Castmagic | DIY Whisper Scripts |
|---|---|---|---|---|
| **Cost** | **$0 (MIT License)** | $15–$20 / month | $10–$39 / month | Paid ASR + LLM API bills |
| **Speed (56-min episode)** | **~42–45s (~75× RT)** on M5 Pro | Upload + cloud queue | Cloud processing wait | Upload + API polling |
| **Platforms & Deployment** | **Apple Silicon MLX + Linux/Win Docker (`faster-whisper`)** | Cloud only | Cloud only | Often Mac-only or CUDA-only |
| **Audio Privacy** | **100% on-device / self-hosted** — never uploaded | Cloud servers | Cloud servers | 3rd-party API servers |
| **ASR Keys / `HF_TOKEN`** | **Zero** ASR keys, **zero** `HF_TOKEN` | Subscription account | Subscription account | OpenAI key + gated `HF_TOKEN` |
| **Interactive Web Reader** | Zero-dep **Light/Dark SPA** + synced audio + `⌘K` search | Web/mobile app | Mobile app | None (raw `.txt`) |
| **Ask This Episode (`⌘J`)** | **Grounded Q&A + clickable `[MM:SS]` audio citations** | Paid tier | Paid tier | None |
| **RSS / OPML Auto-Watch** | Built-in **`podlocal feed`** + **`podlocal watch`** + UI modal | Built-in | Built-in | DIY cron scripts |
| **EN ↔ ZH Bilingual** | Built-in Podwise **`purple_bg`** across all 7 sections & turns | Paid tier | Limited | Manual prompts |
| **Export Ownership** | **Obsidian**, **Notion** (MCP/REST), **SRT/VTT**, **HTML**, **JSON** | Notion / Readwise | Readwise / Notion | Plain text only |
| **Supported Sources** | **小宇宙**, **Apple Podcasts**, **Spotify**, **YouTube**, **RSS**, local audio | Major feeds | Major feeds | Manual MP3 only |

---

## Local Apple Silicon Performance

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon Benchmark — 56 minutes of audio processed in ~42–45 seconds" width="100%" />
</div>

- **Apple Silicon Native (`--asr-backend mlx`, default on macOS arm64)**:
  - **Speaker Diarization**: [`Senko`](https://github.com/narcotic-sh/senko) CoreML Pyannote VAD + CAM++ embeddings on Apple Neural Engine — **zero `HF_TOKEN`**, handles intro/outro BGM cleanly (`6.13s` for 55:57 audio, ~548× RT; automatic pure-MLX Sortformer v2.1 fallback included).
  - **Speech Recognition (ASR)**: [`mlx-community/Qwen3-ASR-1.7B-8bit`](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) via `mlx-audio` — turn-aware batched decoding excelling at Mandarin, English, and mid-sentence ZH–EN code-switching (`35.91s` for 234 turns / 20,940 chars, ~93× RT).
- **Cross-Platform Fallback (`--asr-backend faster-whisper`, automatic on Linux / Windows / Docker)**:
  - Uses `faster-whisper` (`int8` on CPU / `float16` on NVIDIA CUDA) with lazy imports so zero Apple-specific dependencies are required outside macOS arm64.
- **Zero-Dependency Exporters & Web UI**: Pure Python stdlib (`ThreadingHTTPServer` with HTTP `Range` audio streaming, grounded BM25 Ask-Episode RAG, RSS/OPML feeds, Obsidian/SRT/VTT/HTML/Notion exporters) — zero Node/npm build steps and zero external frontend CDNs.

---

## Quick Install

### Option A: Docker / Docker Compose (Linux / Windows / NAS / Self-Hosted)

Run immediately without cloning the repo (prebuilt `linux/amd64` + `linux/arm64` image on GHCR):

```bash
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest
```

Or use `docker-compose.yml` (pulls `ghcr.io/jinghaozhao/podlocal:latest` automatically; add `--profile ollama` for a 100% offline local LLM sidecar):

```bash
git clone https://github.com/JinghaoZhao/podlocal.git
cd podlocal

# Web Reader + faster-whisper ASR (open http://localhost:8765)
docker compose up -d

# Or include a 100% local Ollama sidecar for offline synthesis & Ask Episode Q&A:
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
```

*(Episodes persist in `./episodes`. To use an Ollama server running on your host instead of the sidecar, set `OLLAMA_HOST=http://host.docker.internal:11434`.)*

### Option B: Native Apple Silicon (~75× RT MLX + CoreML)

**Zero-clone 1-liner** with [`uv`](https://docs.astral.sh/uv/getting-started/installation/) (`uvx`):

```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```

Or clone for full local CLI & development:

```bash
git clone https://github.com/JinghaoZhao/podlocal.git
cd podlocal

# Install uv via Homebrew (or see https://docs.astral.sh/uv/getting-started/installation/)
command -v uv >/dev/null || brew install uv

uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -e .

# Optional extras:
#   uv pip install --python .venv/bin/python ".[youtube]"   # YouTube URLs
#   uv pip install --python .venv/bin/python ".[whisper]"   # faster-whisper backend
```

*(First Apple Silicon transcription downloads open `Qwen3-ASR-1.7B-8bit` MLX weights (~2 GB) and Senko CoreML weights automatically — **no HuggingFace token required**.)*

### 1-Click Browser Capture (Bookmarklet)

Open the **"+ Add Podcast"** modal inside `podlocal ui` and drag the **`🎙️ Send to PodLocal`** pill onto your browser's bookmarks bar. Clicking it on any **Xiaoyuzhou**, **Apple Podcasts**, **Spotify**, or **YouTube** episode page opens PodLocal with `/?add=<url>` prefilled and ready to run in one click.

### Option C: Install as an AI Agent Skill (Antigravity / Claude Code / Codex / Cursor)

```bash
# Universal (skills.sh CLI)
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
  --asr-backend auto \
  --export obsidian,notion-md,srt,vtt,html

# Stage-by-stage commands
podlocal ingest "<URL_OR_AUDIO>"
podlocal transcribe episodes/<episode_id> [--asr-backend auto|mlx|faster-whisper] [--backend senko|sortformer]
podlocal synthesize episodes/<episode_id> --llm ollama:qwen3:8b   # or openai:gpt-4.1-mini / anthropic:claude-sonnet-4-5
podlocal export episodes/<episode_id> --format obsidian|notion-md|srt|vtt|html|all

# RSS subscriptions & OPML auto-watch
podlocal feed add "https://feeds.example.com/podcast.xml"
podlocal feed import subscriptions.opml
podlocal feed list
podlocal feed remove <feed_id>
podlocal watch --once --limit 1 --llm ollama:qwen3:8b --export obsidian,srt
podlocal watch --interval 3600 --llm auto --export obsidian

# Launch local Web Reader
podlocal ui [--host 127.0.0.1] [--port 8765] [--episodes-dir episodes] [--demo] [--no-open]
```

**Supported Synthesis & Ask-Episode Providers (`--llm`):**
- **`auto`**: Auto-detects local Ollama (`OLLAMA_HOST`, default `http://localhost:11434`), then `OPENAI_API_KEY`, then `ANTHROPIC_API_KEY` (and Ask Episode falls back cleanly to pure-Python grounded timestamp citations when no LLM is running).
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
Podcast URL / OPML Feed / Audio File (小宇宙 · Apple Podcasts · Spotify · YouTube · RSS · Local)
  │
  ├─ Stage 1: Ingest & RSS Auto-Watch (stdlib Python: ingest.py + feeds.py)
  │    └─ episodes/<id>/{metadata.json, shownotes.md, audio.<ext>}
  │
  ├─ Stage 2: Cross-Platform Local Diarization + ASR
  │    ├─ Apple Silicon: afconvert + Senko CoreML VAD/CAM++ + MLX Qwen3-ASR (~75× RT)
  │    └─ Linux / Windows / Docker: ffmpeg + faster-whisper (CPU int8 / CUDA float16)
  │
  ├─ Stage 3: Synthesis, EN↔ZH Translation & Grounded Q&A (synthesize.py / AI Agent)
  │    └─ Ollama / OpenAI-compatible / Anthropic / AI Agent ──▶ notes.json
  │
  └─ Stage 4: Read, Chat & Export Anywhere (zero extra deps)
       ├─ Interactive Web Reader (podlocal ui — synced audio, Ask Episode ⌘J, ⌘K search, RSS modal)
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

- **Apple Silicon Native**: macOS M1–M5 (16 GB+ unified memory recommended), Python 3.11–3.13
- **Linux / Windows / Self-Hosted**: Docker & Docker Compose (or Python 3.11–3.13 with `pip install ".[whisper]"`) + `ffmpeg`
- **Optional**: Local [Ollama](https://ollama.com/), OpenAI/Anthropic API key, or an AI Agent with Notion MCP

---

## Sister Project

Looking for a **lightweight, pure Notion-MCP Agent Skill** without the Web UI, Docker, or multi-format CLI? Check out our sister repository: **[podcast-to-notion-skill](https://github.com/JinghaoZhao/podcast-to-notion-skill)**.

---

## License

[MIT](./LICENSE) — if PodLocal saved you a $20/month podcast subscription, consider giving the repo a ⭐!
