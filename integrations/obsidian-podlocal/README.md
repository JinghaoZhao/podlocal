# PodLocal Bridge Plugin for Obsidian (Desktop & Mobile)

Zero-dependency Obsidian plugin connecting your vault directly to a local (`http://127.0.0.1:8765`) or LAN / Tailscale (`http://100.x.y.z:8765`) [PodLocal](https://github.com/JinghaoZhao/podlocal) server.

## Features

1. **Sync Processed Episodes to Vault (Dual-Note Split Transcript Ready)**:
   - Pulls structured Obsidian Markdown notes (YAML frontmatter, `[!summary]`/`[!tip]`/`[!quote]` callouts, `[[wiki-links]]` glossary, mindmap, and resources) into your chosen vault folder (`Podcasts/` by default).
   - **Dual-note split mode (enabled by default)**: Writes the full speaker-labeled `[MM:SS]` transcript into `Podcasts/Transcripts/<slug>-transcript.md` and links it via `transcript: "[[Transcripts/<slug>-transcript]]"` so daily vault search stays clean. *(Optional: add `/^Podcasts\/Transcripts\//` under Obsidian **Settings → Files and links → Excluded files**.)*
2. **Send Podcast URL to Queue**:
   - Paste any Apple Podcasts, Xiaoyuzhou (小宇宙), Spotify, YouTube, Overcast, Pocket Casts, or RSS episode URL inside Obsidian to queue local speaker-diarized transcription on your Mac, PC, Linux server, or NAS.
3. **Ask Podcast Library & Insert Cited `[MM:SS]` Answer**:
   - Query across your entire local podcast archive (either synthesized with your configured server LLM / local Ollama, or `llm="none"` pure-local CJK-bigram + English BM25 excerpts) and insert `[MM:SS]` speaker citations directly at your active editor cursor.
4. **Works on Desktop & Obsidian Mobile Over Tailscale**:
   - Uses Obsidian's native `requestUrl` transport (no CORS issues) and supports `PODLOCAL_API_TOKEN` (`--api-token`) Bearer authentication (`main@eaa1731+`).

## 30-Second Manual Install

Copy this folder into your vault's `.obsidian/plugins/podlocal-bridge/` directory:

```bash
mkdir -p "/path/to/YourVault/.obsidian/plugins/podlocal-bridge"
cp integrations/obsidian-podlocal/{manifest.json,main.js,styles.css} \
  "/path/to/YourVault/.obsidian/plugins/podlocal-bridge/"
```

Then open **Obsidian Settings → Community plugins**, reload plugins, enable **PodLocal**, and run a running PodLocal server (`podlocal ui` on `main`, or `ghcr.io/jinghaozhao/podlocal:latest`).

> **Distribution & version scope**: PodLocal Bridge `0.1.0` currently provides manual installation instructions on the `main` branch (copying `manifest.json`, `main.js`, and `styles.css`; not yet published as a standalone BRAT release or listed in the official `community.obsidian.md` directory). Dual-note split export (`GET /api/episodes/<id>/export/obsidian?split=1`) requires a `main`-branch or updated `ghcr.io/jinghaozhao/podlocal:latest` server; when connecting to a `v0.6.1` server, disable *Split full transcript into companion note* to use single-file export (the plugin also falls back automatically if the server returns single-file Markdown).
