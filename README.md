<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — Open-Source AI-Native Local Podcast Client & Knowledge Base" width="100%" />

# PodLocal

**Open-source, AI-native local podcast client & knowledge base — a local-first Podwise & Snipd alternative with built-in podcast discovery, local Ollama & OpenAI-compatible AI providers, 9-language bilingual notes, Ask Your Library RAG, and 11 PKM/study exports.**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: macOS · Linux · Docker · iOS](https://img.shields.io/badge/Platform-macOS_App_%C2%B7_Linux%2FWin_Docker_%C2%B7_iOS-111827?style=flat-square&logo=apple&logoColor=white)](#download--run)
[![Local ASR: MLX + CoreML + faster-whisper](https://img.shields.io/badge/Local_ASR-MLX_%2B_CoreML_%C2%B7_faster--whisper-7C3AED?style=flat-square)](#local-apple-silicon-performance)
[![AI: Local Ollama & OpenAI-Compatible](https://img.shields.io/badge/AI_Providers-Local_Ollama_%2B_OpenAI--Compatible-0EA5E9?style=flat-square)](#visual-ai-provider-setup)
[![iOS TestFlight Beta](https://img.shields.io/badge/iOS_Beta-Join_TestFlight-007AFF?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AHvpt3Fr)
[![Official Raycast Script Commands](https://img.shields.io/badge/Raycast-Official_Script_Commands-FF6363?style=flat-square&logo=raycast&logoColor=white)](https://github.com/raycast/script-commands/tree/master/commands/media/podlocal)
[![Featured in: open-source-mac-os-apps (52k★)](https://img.shields.io/badge/Featured_in-open--source--mac--os--apps_(52k★)-10B981?style=flat-square&logo=apple)](https://github.com/serhii-londar/open-source-mac-os-apps)
[![Companion skill in: agentic-awesome-skills (51k★)](https://img.shields.io/badge/Companion_skill_in-agentic--awesome--skills_(51k★)-059669?style=flat-square&logo=github)](https://github.com/sickn33/agentic-awesome-skills/blob/main/skills/podcast-local-notes/SKILL.md)
[![Official MCP Registry](https://img.shields.io/badge/MCP_Registry-io.github.JinghaoZhao%2Fpodlocal-4F46E5?style=flat-square)](https://registry.modelcontextprotocol.io/v0.1/servers?search=podlocal)
[![PodLocal MCP Server](https://glama.ai/mcp/servers/JinghaoZhao/podlocal/badges/score.svg)](https://glama.ai/mcp/servers/JinghaoZhao/podlocal)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-jinghaozhao-podlocal-57a20d84/badge.svg)](https://www.tensorblock.co/mcp/servers/github-jinghaozhao-podlocal-57a20d84)


**English** | [简体中文](./README_CN.md) | [日本語](./README_JA.md) | [한국어](./README_KO.md)

<h3><a href="https://podlocal.madvincent.app/demo/">🚀 Try Live Sample Note (Zero Install)</a> &nbsp;·&nbsp; <a href="https://testflight.apple.com/join/AHvpt3Fr">📱 Join iOS &amp; macOS Beta (TestFlight) →</a></h3>

</div>

---

**PodLocal** turns any podcast into a fast, private, searchable knowledge base — **100% local and self-hosted**, with **zero monthly subscriptions**, **zero cloud transcription APIs**, and **zero vendor lock-in**.

### What's New in `v0.6.1` — Native Desktop Apps, Zero-Token Cross-Platform Diarization & Raycast

- **Native Compiled Installers (Zero Browser Popups, Zero Gatekeeper Warnings)**: Apple-notarized Universal SwiftUI **`PodLocal-macOS-Universal.dmg`** (`arm64 + x86_64`), **Windows x64** (`PodLocal-Windows-x64-Setup.exe`), **Linux x86_64** (`PodLocal-x86_64.AppImage` & `.deb` with bundled Qt6), **macOS + iOS/iPadOS TestFlight** ([**Join Public Beta →**](https://testflight.apple.com/join/AHvpt3Fr)), 1-line `install.sh`, zero-clone `uvx`, and multi-arch **Docker** (`linux/amd64` + `linux/arm64` + `--profile ollama`).
- **Zero-Token Diarization Everywhere**: CoreML **Senko** on Apple Silicon + **sherpa-onnx** (Pyannote 3.0 ONNX + 3D-Speaker ERes2Net) on Linux/Windows/Docker — zero `HF_TOKEN`, zero gated approvals.
- **Obsidian Bridge Plugin (Manual Install on `main`), Raycast & Apple Shortcuts**: Built-in zero-dependency Obsidian plugin ([`integrations/obsidian-podlocal/`](integrations/obsidian-podlocal/), manual 3-file install on `main` — syncs notes into your vault, queues podcast URLs, and inserts `[MM:SS]` cited Q&A over localhost or Tailscale; dual-note split transcripts require a `main`/latest-Docker server, while connecting to a `v0.6.1` server uses single-file export), two script commands accepted into the [**official `raycast/script-commands` repository (`commands/media/podlocal`)**](https://github.com/raycast/script-commands/tree/master/commands/media/podlocal) (add the script directory in Raycast Settings with a running `podlocal ui` server; mirrored in `integrations/raycast/`), plus Siri / Apple Shortcuts.
- **Built-in Podcast Search & Universal Inputs**: Discover any show via Apple iTunes right inside PodLocal (`🔍 Discover` or `podlocal search`), subscribe via RSS / OPML auto-watch (`podlocal watch`), or paste links from **Apple Podcasts, Spotify, Overcast, Pocket Casts, Castro, Substack, Podbean, Castbox, Transistor, Buzzsprout, Snipd, YouTube, Xiaoyuzhou, RSS, and local audio**.
- **Visual AI Provider Setup (`⚙️ Settings` / `⌘,`)**: 1-click presets & direct API key links across **13 Web/CLI presets (including Custom; 9 in native iOS/macOS)** — **Ollama (Free Local), Google Gemini (Free Tier), Groq (Ultra-Fast Free Tier), OpenRouter (450+ models), OpenAI, xAI Grok, Together AI, Mistral AI, DeepSeek, SiliconFlow, LM Studio, vLLM/MLX-LM/llama.cpp, and Custom** — with live **`Test Connection`** and masked `0600` local storage (`~/.podlocal/config.json`). *(PodLocal removed built-in Anthropic / Claude presets from source starting at commit `366e3c7`; the pre-compiled `v0.6.1` release binaries predated this change.)*
- **Universal 9-Language Bilingual Mode (`--target-lang`)**: Optional side-by-side translation to **English, 中文, 日本語, 한국어, Español, Français, Deutsch, Português**, or clean **Monolingual (`none`)** — ideal for international podcast research and language immersion.
- **11 Export Targets**: **Obsidian**, **Notion (MCP + REST API)**, **Readwise (API + CSV)**, **Logseq**, **Tana Paste**, **Anki Flashcards (`.tsv`)**, **Clean Markdown (Bear / Apple Notes / Craft / Capacities)**, **SRT**, **VTT**, **Standalone HTML**, and **JSON**.
- **Ask This Episode (`⌘J`) & Ask Your Library (`⌘⇧J` / `podlocal ask`)**: Grounded Q&A across a single episode or your entire podcast library with clickable **`[MM:SS]`** timestamp pills that jump the audio player straight to the exact quote.

---

## Interactive Web Reader Preview

> **[Open a Real Playable Sample Note →](https://podlocal.madvincent.app/demo/)** *(zero install — explore a real bundled PodLocal episode with bilingual EN/中文 toggle, clickable `[MM:SS]` audio scrubbing, collapsible Mindmap, offline Ask This Episode search, and 1-click `.md` / `notes.json` download right in your browser!)*

<div align="center">
  <img src="./assets/podlocal-demo.gif" alt="PodLocal Walkthrough — Interactive Bilingual Reader, Ask Your Library (Cmd+J) RAG with Clickable Timestamps, and Dark Mode Studio" width="100%" />
</div>

<details>
<summary>View full-resolution screenshots (Light Reader · Ask This Episode · Dark Studio)</summary>

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal Interactive Web Reader — Light Mode with Synced Audio Player and Bilingual Notes" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode (⌘J) — Grounded Podcast Q&A with Clickable Timestamp Citations" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal Interactive Web Reader — Dark Mode with Interactive 2-Level Mindmap and Cross-Episode Search" width="100%" />
</div>

</details>

---

## Why PodLocal? (Honest Comparison)

| Feature | **PodLocal (MIT)** | **Podwise** | **Snipd** | **MacWhisper** |
| --- | --- | --- | --- | --- |
| **Pricing** | **Free & Open Source (MIT, local processing)** | Standard \$9.90 / Pro \$19.90/mo (monthly) | Free tier · Premium \$11.99/mo (monthly; regional prices may vary) | Free / Pro one-time |
| **Local Transcription** | **75× RT Apple Silicon MLX + CoreML** · `faster-whisper` on Linux/Win · On-device Apple Speech on iOS | Cloud only | Cloud only | Local Whisper (macOS) |
| **Zero-`HF_TOKEN` Speaker Diarization** | **Yes** (CoreML Senko + `sherpa-onnx`) | Cloud | Cloud | Pro tier |
| **AI Notes & Q&A Privacy** | **100% local via Ollama/LM Studio** on Mac/Linux/Docker (or BYO key across OpenAI-compatible providers on iPhone/desktop) | Cloud | Cloud | Basic summary |
| **Cross-Episode Library RAG (`⌘⇧J`)** | **Built-in** (offline BM25 + LLM, clickable `[MM:SS]` audio jump) | Limited | Partial | No |
| **9-Language Bilingual Notes** | **Built-in** (side-by-side EN/中文/JA/KO/ES/FR/DE/PT) | EN ↔ ZH focus | No | Translation only |
| **PKM & Study Exports** | **11 formats** (Obsidian, Notion, Readwise, Logseq, Tana, Anki, SRT/VTT, HTML, JSON) | Notion / Readwise | Readwise / Notion / Obsidian | Text / SRT / VTT |
| **Platforms** | **macOS · Windows · Linux · Docker · iOS TestFlight** | Web / Mobile | iOS / Android | macOS only |

---

## Download & Run

### 1. Native Desktop Apps (Standalone Window, Zero Browser Popups)
Download the compiled installer for your OS from the latest [GitHub Release](https://github.com/JinghaoZhao/podlocal/releases/latest):

| Platform | Download | Notes |
| --- | --- | --- |
| **macOS (Apple Silicon & Intel)** | **[`PodLocal-macOS-Universal.dmg`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-macOS-Universal.dmg)** or `brew install --cask jinghaozhao/tap/podlocal` | Native SwiftUI Universal `.app` — **Developer ID signed & Apple Notarized** (zero Gatekeeper warning, zero browser redirect) |
| **macOS & iOS / iPadOS Beta** | **[Join Apple TestFlight →](https://testflight.apple.com/join/AHvpt3Fr)** | Official Apple-signed native SwiftUI app for iPhone, iPad & Mac |
| **Windows (x64)** | **[`PodLocal-Windows-x64-Setup.exe`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-Windows-x64-Setup.exe)** | Standalone native-window desktop installer (WebView2, zero Python required) |
| **Linux (x86_64)** | **[`.AppImage`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-x86_64.AppImage)** · **[`.deb`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-Linux-x86_64.deb)** | Standalone native-window desktop app (bundled PyQt6 + QtWebEngine, Ubuntu 22.04+ glibc, zero Python required) |

### 2. Zero-Clone 1-Liner (`uvx` — macOS / Linux)
Try the full interactive Web Reader in seconds with zero `git clone` and zero venv setup:
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```
Or install `podlocal` permanently on macOS/Linux using the bundled [`install.sh`](./install.sh) (uses `uv tool install`, auto-selects MLX on Apple Silicon or `faster-whisper` on Linux/Intel):
```bash
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal && bash install.sh
```

### 3. Self-Hosted Docker (Linux / Windows / NAS / NVIDIA GPU)
Zero-clone 1-liner using the prebuilt multi-arch (`linux/amd64` + `linux/arm64`) GHCR image:
```bash
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest
```
Or use Docker Compose with an optional 100% offline **Ollama** sidecar:
```bash
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
# Open http://localhost:8765
```

### 4. Mobile PWA & Native SwiftUI iOS App (`apps/ios/`)
- **Mobile PWA (iOS & Android today)**: Open your PodLocal URL on mobile Safari/Chrome and tap **Add to Home Screen** — includes `manifest.json`, Lock Screen `MediaSession` controls, and responsive reader UI.
- **Native SwiftUI iOS App (`apps/ios/`, `v1.1`)**: Standalone + Multi-Device Sync SwiftUI client (`iOS 17.0+`, zero external SPM deps) with Podwise/Snipd-grade Now Playing (`Player | Transcript | Chapters`, live synced bilingual subtitles, 1-tap `✨ Clip Highlight`, Sleep Timer, 0.75×–3.0× speed, AirPlay), 10 visual BYO AI providers with live connection test & optional Groq/OpenAI Whisper transcription, Apple iTunes discovery + Subscriptions, synced Reader + visual Mindmap + 5-format export, and an iOS **Share Extension**. Build directly in Xcode (`apps/ios/PodLocal.xcodeproj`) — see [`apps/ios/`](./apps/ios/).

<div align="center">
  <img src="./assets/ios-library.png" alt="PodLocal iOS Library" width="250" />
  &nbsp;
  <img src="./assets/ios-player.png" alt="PodLocal iOS Now Playing with Live Bilingual Subtitles & Clip Highlight" width="250" />
  &nbsp;
  <img src="./assets/ios-settings.png" alt="PodLocal iOS Visual AI Provider Settings" width="250" />
</div>

### 5. AI Agent Skill (Antigravity / Codex / Cursor / Windsurf)
Use your existing AI coding agent for zero-extra-API-key synthesis and direct Notion MCP sync:
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## Open & Developer-Friendly AI Platforms — Visual Settings Setup

> **Note on Anthropic / Claude Removal (`366e3c7`+)**: PodLocal removed built-in Anthropic / Claude API & model presets from source starting at commit [`366e3c7`](https://github.com/JinghaoZhao/podlocal/commit/366e3c7) (`v0.6.1` release binaries predated this change; Web/CLI now lists 13 presets including Custom, and native iOS/macOS lists 9 presets) in opposition to Anthropic's developer account lockouts and asymmetrical model restrictions. PodLocal prioritizes **100% local open-weight models (`Ollama`, `LM Studio`, `vLLM`, `MLX-LM`)** and developer-friendly open/cloud APIs.

Open **`⚙️ Settings` (`⌘,`)** in the Web Reader to pick any provider in 1 click, grab a free API key, test the connection live, and choose your default translation language (`None / English / 中文 / 日本語 / 한국어 / Español / Français / Deutsch / Português`). Keys are saved locally with `chmod 0600` in `~/.podlocal/config.json` and automatically shared with the CLI.

| Category | Platforms Included | Highlights |
|---|---|---|
| **100% Free Local Offline** | **Ollama**, **LM Studio**, **vLLM / MLX-LM / llama.cpp** | Zero API keys, zero data leaves your machine |
| **Generous Free Tiers** | **Google Gemini** (`gemini-2.5-flash`), **Groq** (`llama-3.3-70b-versatile`), **OpenRouter** (300+ models), **SiliconFlow** (`Qwen/Qwen3-8B`) | Direct 1-click key signup links inside `⚙️ Settings` |
| **Frontier & Open-Weight Cloud** | **OpenAI**, **xAI (Grok)**, **DeepSeek**, **Together AI**, **Mistral AI**, **Custom OpenAI-Compatible** | Live `Test Connection` probe + per-provider key memory |

---

## Supported Podcast Inputs & 11 Export Targets

### Universal Inputs (`podlocal run` / `podlocal search` / `podlocal feed`)
- **Built-in Discovery**: Live Apple iTunes podcast search (`🔍 Discover` in Web UI or `podlocal search "Acquired"`) + browse & process any episode directly from its RSS feed.
- **Direct Episode URLs**: **Apple Podcasts**, **Spotify** (oEmbed → RSS), **Overcast** (`overcast.fm/+...`), **Pocket Casts** (`pca.st/...`), **Castro**, **Substack Podcasts**, **Podbean**, **Castbox**, **Transistor.fm**, **Buzzsprout**, **Snipd** (`share.snipd.com/...`), **YouTube** (`yt-dlp`), **Xiaoyuzhou (小宇宙)**, **RSS / Atom**, **OPML**, **any web page with JSON-LD `PodcastEpisode` / `<audio>` / `og:audio`**, and local audio files (`.mp3`, `.m4a`, `.wav`, `.flac`, `.ogg`, `.opus`, `.mp4`).
- **1-Click Browser Capture (Bookmarklet)**: Open **"+ Add Podcast"** in `podlocal ui` and drag **`🎙️ Send to PodLocal`** onto your bookmarks bar to capture any episode page with `/?add=<url>`.
- **Official Raycast Script Commands & Apple Shortcuts**: Queue any clipboard/Share-Sheet podcast URL (`send-podcast-to-podlocal.sh`) or query **Ask Your Library** (`ask-podlocal-library.sh`) straight from the [**official `raycast/script-commands` catalog**](https://github.com/raycast/script-commands/tree/master/commands/media/podlocal) or iOS/macOS Apple Shortcuts — see [integrations/README.md](integrations/README.md).

### 11 Export Targets (`--export` / Web UI Export Dropdown)

| Export Target | Format Flag | Details |
|---|---|---|
| **Obsidian Vault** | `obsidian` | YAML frontmatter (`title`, `podcast`, `speakers`, `tags`, `target_language`), `[!summary]`/`[!tip]`/`[!quote]` callouts, `[[keyword]]` glossary, nested Mindmap, timestamped turns, plus optional `--obsidian-split-transcript` to keep raw transcripts in a separate `Transcripts/` subfolder |
| **Notion (MCP & REST)** | `notion-md` | Exact Podwise Notion-flavored Markdown (`purple_bg`, `<audio>`, `<toggle>`, `<callout>`, KaTeX `$` & XML `<` escaping, `≤9,000`-char chunks) + optional direct Notion REST API sync |
| **Readwise (API & CSV)** | `readwise-csv` / `readwise-api` | Official Readwise Highlights CSV (`time_offset` seconds) or direct `POST /api/v2/highlights/` sync via `READWISE_TOKEN` |
| **Logseq** | `logseq` | Native `property:: value` page properties, `- ` nested outliner blocks, and `collapsed:: true` transcript block |
| **Anki Flashcards** | `anki` | Anki 2.1.54+ self-describing `.tsv` (`#separator:tab`, `#deck:PodLocal::<Show>`) generated from Glossary, Q&As, and Bilingual Highlights |
| **Tana Paste** | `tana` | Official `%%tana%%` `#podcast` supertag with 2-space indented `Field:: Value` structure |
| **Universal Markdown** | `markdown` | Clean GitHub-Flavored Markdown for **Bear, Apple Notes, Craft, Capacities, Heptabase, Joplin** |
| **Subtitles (SRT / VTT)** | `srt`, `vtt` | Speaker-prefixed `[Speaker]` cues with optional 2nd-line bilingual subtitles |
| **Standalone HTML & JSON** | `html`, `json` | Single-file zero-CDN Light/Dark offline reader + structured `notes.json` |

---

## Why PodLocal? vs. Podwise, Snipd & Cloud Tools

| Capability | **PodLocal (Open Source)** | [Podwise](https://podwise.ai/pricing/compare) | [Snipd](https://www.snipd.com/pricing) | DIY Whisper Scripts |
|---|---|---|---|---|
| **Cost** | **\$0 local processing (MIT License)** | \$9.90–\$19.90 / month | \$11.99 / month (Free tier capped) | Paid ASR + LLM API bills |
| **Speed (56-min episode)** | **~42–45s (~75× RT)** on Apple M5 Pro | Upload + cloud queue | Cloud processing wait | Upload + API polling |
| **Platforms & Apps** | **macOS App + Linux/Win Docker + PWA + SwiftUI iOS** | Cloud only | Mobile / Cloud only | Single OS scripts |
| **Audio Privacy** | **100% on-device / self-hosted** | Cloud servers | Cloud servers | 3rd-party API servers |
| **ASR Keys / `HF_TOKEN`** | **Zero** ASR keys, **zero** `HF_TOKEN` | Subscription account | Subscription account | OpenAI key + gated `HF_TOKEN` |
| **AI Provider Choice** | **Local Ollama + OpenAI-compatible providers** (Gemini/Groq/GPT/DeepSeek/Grok/Qwen) | Closed cloud LLM | Closed cloud LLM | Hardcoded 1 provider |
| **Ask Episode & Ask Library** | **Single (`⌘J`) + Cross-Episode (`⌘⇧J`) w/ `[MM:SS]` audio jumps** | Paid tier | Paid tier | None |
| **Podcast Search & OPML** | Built-in **iTunes search**, **OPML import**, **`podlocal watch`** | Built-in | Built-in | DIY cron scripts |
| **Multilingual Bilingual** | **9 target languages** (EN/ZH/JA/KO/ES/FR/DE/PT) or monolingual | Paid tier | Limited | Manual prompts |
| **PKM & Study Exports** | **11 formats** (Obsidian, Notion, Readwise, Logseq, Anki, Tana, Bear/MD, SRT/VTT, HTML) | Notion / Readwise | Readwise / Notion | Plain text only |

---

## Local Apple Silicon Performance

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon Benchmark — 56 minutes of audio processed in ~42–45 seconds" width="100%" />
</div>

- **Apple Silicon Native (`--asr-backend mlx`, default on macOS arm64)**:
  - **Speaker Diarization**: [`Senko`](https://github.com/narcotic-sh/senko) CoreML Pyannote VAD + CAM++ embeddings on Apple Neural Engine — **zero `HF_TOKEN`**, `6.13s` for 55:57 audio (~548× RT; automatic pure-MLX Sortformer v2.1 fallback).
  - **Speech Recognition (ASR)**: [`mlx-community/Qwen3-ASR-1.7B-8bit`](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) via `mlx-audio` — `35.91s` for 234 turns / 20,940 chars (~93× RT), excelling at English, Mandarin, Japanese, Korean, and mid-sentence code-switching.
- **Cross-Platform Fallback (`--asr-backend faster-whisper`, automatic on Linux / Windows / Docker)**:
  - Lazy imports keep zero Apple-specific dependencies outside macOS arm64, using `faster-whisper` (`int8` on CPU / `float16` on NVIDIA CUDA).
  - **Zero-Token Cross-Platform Speaker Diarization (`--backend sherpa-onnx` or automatic fallback)**: Install `pip install 'podlocal[whisper,diarize-onnx]'` to enable open-weight [Sherpa-ONNX](https://github.com/k2-fsa/sherpa-onnx) Pyannote 3.0 segmentation + 3D-Speaker embeddings on Linux, Windows, and Docker with **zero `HF_TOKEN`** required.

---

## MCP Server (`podlocal mcp` — Cursor, Windsurf, Raycast, Codex & Agents)

PodLocal ships a zero-dependency **Model Context Protocol (MCP)** STDIO server (`podlocal mcp` / `podlocal-mcp`) exposing 6 local-first tools (`search_podcasts`, `list_episodes`, `get_episode_notes`, `ask_podcast_library`, `transcribe_podcast`, and `export_episode_notes`).

Add to `.cursor/mcp.json`, `.mcp.json`, or your MCP host config (point `--episodes-dir` to your parent library folder containing per-episode subdirectories; full 6-tool schema & troubleshooting in the **[STDIO MCP Setup Guide](https://podlocal.madvincent.app/mcp/)**):

```json
{
  "mcpServers": {
    "podlocal": {
      "command": "uvx",
      "args": [
        "--from",
        "git+https://github.com/JinghaoZhao/podlocal",
        "podlocal-mcp",
        "--episodes-dir",
        "~/PodLocal/episodes"
      ]
    }
  }
}
```

### Try Online on Glama MCP Directory & Inspector

You can inspect PodLocal's MCP server listing on **[Glama MCP Servers (`JinghaoZhao/podlocal`)](https://glama.ai/mcp/servers/JinghaoZhao/podlocal)** to:
- Browse all 6 tool schemas, safety annotations, and server quality score
- Test the server interactively online using **[Glama MCP Inspector](https://glama.ai/mcp/inspector)**

---

## CLI Reference

```bash
# Discover podcasts & browse episodes from Apple iTunes / RSS
podlocal search "Lex Fridman" --country us
podlocal search --episodes "https://lexfridman.com/feed/podcast/"

# Full end-to-end pipeline (ingest → diarize+ASR → synthesize → export)
podlocal run "https://overcast.fm/+..." \
  --llm auto \
  --target-lang ja \
  --export obsidian,readwise-csv,anki,srt

# Ask your entire local podcast library with timestamped citations
podlocal ask "What did guests say about local inference vs cloud APIs?"

# RSS subscriptions & OPML auto-watch
podlocal feed import subscriptions.opml
podlocal feed add "https://feeds.example.com/podcast.xml"
podlocal watch --once --limit 1 --llm auto --target-lang none --export obsidian,logseq

# Export an existing episode to any of the 11 formats (or `all-pkm`)
podlocal export episodes/<episode_id> --format obsidian,logseq,anki,readwise-csv,tana,markdown

# Launch local Web Reader (pass --api-token or $PODLOCAL_API_TOKEN for LAN/Tailscale Bearer & Basic auth; guide: https://podlocal.madvincent.app/self-hosted-podcast-server/)
podlocal ui [--host 127.0.0.1] [--port 8765] [--episodes-dir episodes] [--api-token TOKEN] [--demo] [--no-open]
```

---

## Testing

```bash
PYTHONPATH=src .venv/bin/python -m unittest discover -s tests -v
PYTHONPATH=src .venv/bin/python -m podcast_pipeline.render_notion_md --self-test
```

---

## Engineering Notes & Workflow Feedback

- **Bilingual Engineering Blog (`EN` / `中文`)**:
  - [56-Minute Podcast Diarization & Transcription in ~45s on Apple Silicon Without an `HF_TOKEN`](https://podlocal.madvincent.app/blog/apple-silicon-coreml-mlx-podcast-diarization/) ([中文版](https://podlocal.madvincent.app/blog/apple-silicon-75x-podcast-mlx-zh/))
  - [Building a STDIO MCP Server for a Local Podcast Library Without a Third-Party MCP SDK](https://podlocal.madvincent.app/blog/local-podcast-mcp-server-claude-cursor/) ([中文版](https://podlocal.madvincent.app/blog/local-podcast-stdio-mcp-server-zh/))
  - [Why 20,000-Word Transcripts Break Vault Search: Dual-Note Obsidian Exports & Vectorless Local BM25](https://podlocal.madvincent.app/blog/obsidian-split-transcript-local-bm25-rag/) ([中文版](https://podlocal.madvincent.app/blog/obsidian-split-transcript-bm25-rag-zh/))
  - [Debugging `GLIBC_2.38`, Missing `WebKit2` & a 345 MB `QtWebEngine` Trade-Off in AppImageHub `#13582`](https://podlocal.madvincent.app/blog/linux-appimage-qt-compatibility-case-study/) ([中文版](https://podlocal.madvincent.app/blog/linux-appimage-qt-compatibility-zh/))
  - [Queue Now, Cite Later: Getting Two Local Podcast Commands Accepted Into `raycast/script-commands` (`#1053`)](https://podlocal.madvincent.app/blog/raycast-script-commands-non-login-shell-case-study/) ([中文版](https://podlocal.madvincent.app/blog/raycast-script-commands-macos-podcast-zh/))
- **Workflow Feedback (`[MM:SS]` Timestamp Checks & PKM Setup)**: Tried PodLocal on your own episodes? Share edge cases or workflow notes in **[GitHub Discussions `#9`](https://github.com/JinghaoZhao/podlocal/discussions/9)**.

---

## Sister Project

Looking for a **lightweight, pure AI Agent Skill** without the Web UI, Docker, or iOS app? Check out our sister repository: **[podcast-agent-skill](https://github.com/JinghaoZhao/podcast-agent-skill)** (same 15+ inputs, 11 exports, 9-language & cross-platform core engine, packaged specifically for Antigravity, Codex, Cursor, and OpenClaw).

---

## License

[MIT](./LICENSE) — if PodLocal is useful in your listening and note-taking workflow, consider giving the repo a ⭐!
