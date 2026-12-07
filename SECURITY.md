# Security Policy

## Local-First Privacy Architecture

`podcast-to-notion-skill` is designed so sensitive audio and personal configuration stay on your own machine:

- **100% Local Audio Processing:** Audio normalization (`afconvert` / `ffmpeg`), speaker diarization (Senko CoreML Pyannote VAD + CAM++), and speech recognition (MLX `Qwen3-ASR-1.7B-8bit`) run completely locally on Apple Silicon. Raw audio files are never uploaded to third-party transcription APIs.
- **Zero External ASR Keys or Tokens:** No OpenAI/Deepgram API keys and no `HF_TOKEN` are required.
- **Local-Only Notion Config:** Your Notion database IDs live in `config/notion.json`, which is gitignored. Never commit `config/notion.json` or `episodes/` artifacts to a public repository.
- **No Remote Pipe-to-Shell Installers:** Use package managers (`brew install uv`, `uv`, or `git clone`) rather than piping remote scripts into a shell.

## Supported Versions

| Version | Supported |
| ------- | --------- |
| `0.1.x` | ✅ Active |

## Reporting a Vulnerability

If you discover a security vulnerability (for example in URL parsing, subprocess argument handling, or Notion Markdown escaping), please report it privately rather than opening a public issue:

1. Use **GitHub Private Vulnerability Reporting** via the repository's **Security → Advisories → Report a vulnerability** page.
2. Include a clear description, reproduction steps, and affected files/versions.

We will acknowledge reports within **72 hours** and coordinate a fix and release promptly.
