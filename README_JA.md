<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — オープンソース・ローカルファーストの AI ポッドキャストクライアント" width="100%" />

# PodLocal

**オープンソース・ローカルファーストの AI ポッドキャストクライアント & ナレッジベース（Podwise / Snipd のローカル代替）—— Apple Silicon（MLX + CoreML、約75倍速）または Linux / Windows / Docker（`faster-whisper`）で動作し、英語ポッドキャストの日英バイリンガル精読・マインドマップ・タイムスタンプ付き Q&A・11種類の PKM 出力に対応。**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: macOS · Linux · Docker · iOS](https://img.shields.io/badge/Platform-macOS_App_%C2%B7_Linux%2FWin_Docker_%C2%B7_iOS-111827?style=flat-square&logo=apple&logoColor=white)](#クイックスタート)
[![iOS TestFlight Beta](https://img.shields.io/badge/iOS_Beta-TestFlight_%E5%8F%82%E5%8A%A0-007AFF?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AHvpt3Fr)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-jinghaozhao-podlocal-57a20d84/badge.svg)](https://www.tensorblock.co/mcp/servers/github-jinghaozhao-podlocal-57a20d84)


[English](./README.md) | [简体中文](./README_CN.md) | **日本語** | [한국어](./README_KO.md)

<h3><a href="https://podlocal.madvincent.app/demo/">🚀 実際のサンプルノートを見る（インストール不要）</a> &nbsp;·&nbsp; <a href="https://testflight.apple.com/join/AHvpt3Fr">📱 iOS パブリックベータ (TestFlight) →</a></h3>

</div>

---

## 主な特徴（`v0.4.0`）

- **完全ローカル・爆速文字起こし（APIキー / `HF_TOKEN` 不要）**：Apple Silicon 上で **Senko CoreML**（話者分離）＋ **MLX `Qwen3-ASR-1.7B-8bit`** により、**56分の番組を約45秒（約75倍速）**で処理。Linux / Windows / NAS では **`faster-whisper`**（CPU `int8` / CUDA `float16`）に自動フォールバックします。
- **日英バイリンガル精読モード（`--target-lang ja`）**：要約・要点・Q&A・用語集・ハイライト・2階層マインドマップ・話者別トランスクリプトのすべてに日本語訳を並置表示。英語のテック系ポッドキャスト（Lex Fridman、Acquired 等）の学習・リサーチに最適です。
- **14の AI プラットフォームを GUI でワンクリック設定（`⚙️ Settings` / `⌘,`）**：**Ollama（完全無料ローカル）**、**Google Gemini（無料枠）**、**Groq（高速無料枠）**、**OpenRouter**、**OpenAI**、**Anthropic (Claude)**、**xAI (Grok)**、**DeepSeek**、**Mistral**、**Together AI**、**LM Studio**、**vLLM / MLX-LM**、カスタム互換 API をブラウザから直感的に設定・接続テスト可能。
- **番組検索 & 幅広い入力ソース**：内蔵の Apple iTunes 検索（`🔍 Discover` / `podlocal search`）、RSS / OPML 自動巡回（`podlocal watch`）、さらに **Apple Podcasts、Spotify、Overcast、Pocket Casts、Castro、Substack、Podbean、Castbox、Transistor、Buzzsprout、Snipd、YouTube、ローカル音声** を直接取り込み可能。
- **11種類の PKM・学習エクスポート**：**Obsidian**、**Notion（MCP / REST API）**、**Readwise（API / CSV）**、**Logseq**、**Tana Paste**、**Anki 単語帳（`.tsv`）**、**Clean Markdown（Bear / Apple Notes / Craft）**、**SRT / VTT 字幕**、**単一 HTML**、**JSON**。
- **Ask This Episode（`⌘J`）＆ Ask Your Library（`⌘⇧J`）**：エピソード単体または全ライブラリを横断検索・質問でき、回答内の **`[MM:SS]`** バッジをクリックすると音声プレーヤーがその秒数へ即座にジャンプします。

<div align="center">
  <img src="./assets/podlocal-demo.gif" alt="PodLocal Web Reader" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode" width="100%" />
</div>

---

## クイックスタート

### 1. macOS Apple Silicon アプリ（ダブルクリックで起動）
最新の [GitHub Releases](https://github.com/JinghaoZhao/podlocal/releases) から **`PodLocal-macOS-AppleSilicon.zip`** をダウンロード・解凍し、**`PodLocal.app`** をダブルクリックするだけです。

### 2. クローン不要の 1 行起動（`uvx`）
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```

### 3. Docker でセルフホスト（Linux / Windows / NAS）
```bash
# マルチアーキテクチャ（amd64 / arm64）公式イメージ
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest

# Ollama 同梱の完全オフライン構成
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
```

### 4. CLI で日英バイリンガル生成 & Obsidian / Anki 出力
```bash
podlocal run "https://overcast.fm/+..." \
  --llm auto \
  --target-lang ja \
  --export obsidian,anki,readwise-csv,srt
```

### 5. モバイル PWA & ネイティブ SwiftUI iOS アプリ（`apps/ios/`）
- モバイルブラウザの「ホーム画面に追加」で PWA としてすぐ利用可能（ロック画面再生コントロール対応）。
- ネイティブ iOS アプリ（SwiftUI + Share Extension）は [`apps/ios/`](./apps/ios/) に収録しています。

---

## ライセンス

[MIT](./LICENSE) — 役に立ったらぜひ ⭐ Star で応援してください！
