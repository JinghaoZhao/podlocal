#!/usr/bin/env bash
set -euo pipefail

# PodLocal 1-command installer for macOS (Apple Silicon / Intel) & Linux
# Installs `podlocal` cleanly via `uv tool install` with zero repo clone required.

REPO_URL="${PODLOCAL_REPO_URL:-git+https://github.com/JinghaoZhao/podlocal.git}"
OS="$(uname -s)"
ARCH="$(uname -m)"

echo "==> PodLocal Installer (${OS}/${ARCH})"

export PATH="/opt/homebrew/bin:/usr/local/bin:${HOME}/.local/bin:${HOME}/.cargo/bin:${PATH}"

ensure_uv() {
  if command -v uv >/dev/null 2>&1; then
    return 0
  fi

  echo "==> 'uv' not found — installing uv..."
  if [[ "${OS}" == "Darwin" ]] && command -v brew >/dev/null 2>&1; then
    brew install uv
    return 0
  fi

  if command -v python3 >/dev/null 2>&1; then
    if python3 -m pip install --user --upgrade uv >/dev/null 2>&1; then
      export PATH="$(python3 -m site --user-base)/bin:${PATH}"
      if command -v uv >/dev/null 2>&1; then
        return 0
      fi
    fi
  fi

  echo "Could not install 'uv' automatically." >&2
  echo "Please install uv from https://docs.astral.sh/uv/getting-started/installation/ and re-run this script." >&2
  exit 1
}

ensure_uv

# On Apple Silicon macOS, default dependencies automatically include MLX + CoreML Senko.
# On Linux / Intel macOS, install the `whisper` extra for local faster-whisper transcription.
if [[ "${OS}" == "Darwin" && "${ARCH}" == "arm64" ]]; then
  SPEC="${REPO_URL}"
  echo "==> Apple Silicon detected: installing PodLocal with MLX + CoreML Senko..."
else
  SPEC="podlocal[whisper] @ ${REPO_URL}"
  echo "==> ${OS}/${ARCH} detected: installing PodLocal with faster-whisper backend..."
fi

uv tool install --python 3.12 --force "${SPEC}"

echo ""
echo "PodLocal installed successfully!"
echo ""
echo "Quick Start:"
echo "  podlocal ui --demo                # Open interactive Web UI with built-in demo"
echo "  podlocal ui                       # Open your local PodLocal library & Settings"
echo "  podlocal search \"Lex Fridman\"     # Discover & subscribe to podcasts from CLI"
echo "  podlocal run <podcast_url>        # Ingest -> Transcribe -> Bilingual Notes"
echo ""
echo "Tip: Open Settings (gear icon) in the Web UI to configure free Ollama, Gemini, DeepSeek, or OpenRouter."
