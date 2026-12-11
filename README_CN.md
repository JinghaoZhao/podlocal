<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — 开源 AI 原生本地播客客户端与知识库" width="100%" />

# PodLocal

**开源、AI 原生本地播客客户端与知识库（Podwise / Snipd 本地平替）—— 内置全网播客搜索与 RSS 追更、14 家 AI 平台可视化一键配置、9 种目标语言双语精读、跨节目知识库问答，以及 11 种笔记/卡片导出。**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: macOS · Linux · Docker · iOS](https://img.shields.io/badge/Platform-macOS_App_%C2%B7_Linux%2FWin_Docker_%C2%B7_iOS-111827?style=flat-square&logo=apple&logoColor=white)](#下载与运行)
[![Local ASR: MLX + CoreML + faster-whisper](https://img.shields.io/badge/Local_ASR-MLX_%2B_CoreML_%C2%B7_faster--whisper-7C3AED?style=flat-square)](#apple-silicon-本地性能实测)
[![AI: 14 Platforms](https://img.shields.io/badge/AI_Providers-14_家平台_(免费_Ollama%2FGemini%2FDeepSeek%2F硅基流动)-0EA5E9?style=flat-square)](#14-家-ai-平台可视化一键配置)
[![iOS TestFlight 公测](https://img.shields.io/badge/iOS_公测-加入_TestFlight-007AFF?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AHvpt3Fr)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)

[English](./README.md) | **简体中文** | [日本語](./README_JA.md) | [한국어](./README_KO.md)

<h3><a href="https://podlocal.madvincent.app/">🚀 在线交互式 Demo（零安装）</a> &nbsp;·&nbsp; <a href="https://testflight.apple.com/join/AHvpt3Fr">📱 加入 iOS 公开测试（TestFlight）→</a></h3>

</div>

---

**PodLocal** 把完整的 **Podwise / Snipd** 体验搬到你自己的设备与私有服务器 —— **零月费订阅、零云端语音 API、零 HuggingFace Token、零平台锁定**。

### `v0.4.0` 全新升级亮点

- **开箱即用，全端覆盖**：提供 **macOS 双击即用 `PodLocal.app`**（在 [Releases](https://github.com/JinghaoZhao/podlocal/releases) 下载 `PodLocal-macOS-AppleSilicon.zip`）、一行 `install.sh`、零克隆 `uvx`、多架构 **Docker**（`linux/amd64` + `linux/arm64` + `--profile ollama`）、**移动端 PWA**（支持锁屏播放控制），以及原生 **SwiftUI iOS 客户端**（`apps/ios/`，[**立即加入 TestFlight 公测 →**](https://testflight.apple.com/join/AHvpt3Fr)）。
- **内置播客搜索 + 全平台输入**：在界面内直接搜索全球与中文播客（`🔍 Discover` 或 `podlocal search "硅谷101"`）、导入 OPML 开启 `podlocal watch` 自动追更，同时支持 **小宇宙、Apple Podcasts、Spotify、Overcast、Pocket Casts、Castro、Substack、Podbean、Castbox、Transistor、Buzzsprout、Snipd、YouTube、RSS 及本地音频**。
- **14 家 AI 平台可视化一键配置（`⚙️ Settings` / `⌘,`）**：无需手改环境变量，点选即可切换 **Ollama（免费本地）、DeepSeek、硅基流动 SiliconFlow（国内友好免费额度）、Google Gemini（免费额度）、Groq、OpenRouter（300+ 模型）、OpenAI、Anthropic (Claude)、xAI (Grok)、Together AI、Mistral、LM Studio、vLLM/MLX-LM、自定义接口**，内置免费 Key 申请入口与 **实时「测试连接」**。
- **9 种语言通用双语精读（`--target-lang`）**：英文播客自动呈现 Podwise 标志性的 **紫底 `purple_bg` 中英双语对照**，同样支持翻译为 **日本語、한국어、Español、Français、Deutsch、Português、English** 或纯单语模式（`none`）。
- **11 种主流知识库与学习格式导出**：**Obsidian**、**Notion（MCP + REST API）**、**Readwise（API + CSV）**、**Logseq**、**Tana Paste**、**Anki 闪卡（`.tsv`）**、**通用 Markdown（Bear / Apple Notes / Craft / Capacities）**、**SRT / VTT 双语字幕**、**单文件离线 HTML** 与 **JSON**。
- **单期问答（`⌘J`）+ 跨节目知识库问答（`⌘⇧J` / `podlocal ask`）**：严格基于原逐字稿溯源回答，附带可点击的 **`[MM:SS]`** 时间戳胶囊，点一下即可把音频精准跳到原话所在秒数。

---

## 交互式 Web 阅读器预览

> **[点击在线体验交互式 Demo →](https://podlocal.madvincent.app/)** *（无需安装，直接在浏览器体验 `⚙️ Settings` 14 家 AI 预设、**Ask This Episode（`⌘J`）** 带时间戳跳转的播客问答、同步音频播放、中英双语紫底切换、折叠思维导图、`⌘K` 全文搜索与 11 种导出！）*

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal 交互式 Web 阅读器 — 浅色模式（同步音频播放器 + 中英双语紫底摘要）" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode（⌘J）— 基于逐字稿的播客问答与可点击时间戳溯源" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal 交互式 Web 阅读器 — 深色模式（交互式 2 层思维导图 + 跨节目全文搜索）" width="100%" />
</div>

---

## 下载与运行

### 1. macOS Apple Silicon 客户端（双击即用，无需敲命令）
前往最新 [GitHub Release](https://github.com/JinghaoZhao/podlocal/releases) 下载 **`PodLocal-macOS-AppleSilicon.zip`**，解压后直接双击 **`PodLocal.app`**，即可自动启动本地服务并打开浏览器 `http://127.0.0.1:8765`。

### 2. 零克隆一行体验（`uvx` — macOS / Linux）
无需 `git clone`、无需手动建虚拟环境，一行命令立刻在本地体验完整阅读器：
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```
或运行仓库自带的 [`install.sh`](./install.sh) 永久安装 `podlocal` 命令（自动在 Apple Silicon 安装 MLX，在 Linux/Intel 安装 `faster-whisper`）：
```bash
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal && bash install.sh
```

### 3. Docker 自托管（Linux / Windows / NAS / NVIDIA GPU）
无需克隆仓库，直接拉取 GHCR 预构建多架构（`linux/amd64` + `linux/arm64`）镜像一行启动：
```bash
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest
```
或使用 Docker Compose 附带 100% 离线本地 Ollama 容器：
```bash
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
# 浏览器打开 http://localhost:8765
```

### 4. 移动端 PWA 与原生 SwiftUI iOS 客户端（`apps/ios/`）
- **移动端 PWA（iOS / Android 立即可用）**：手机浏览器打开你的 PodLocal 地址并点击「添加到主屏幕」，支持锁屏 `MediaSession` 音频控制与移动阅读排版。
- **原生 SwiftUI iOS 客户端（`apps/ios/`）**：支持独立使用（内置播客搜索、原生 `AVPlayer` + 锁屏/灵动岛控制、Keychain 存储免费 Gemini/DeepSeek Key）与一键连接自托管 Mac/NAS PodLocal 服务器同步完整库，并自带 iOS **Share Extension**（小宇宙/Apple Podcasts 一键分享到 PodLocal）。

### 5. 作为 AI Agent Skill 使用（Antigravity / Claude Code / Codex / Cursor）
复用你现有的 AI Coding Agent 完成总结翻译与 Notion MCP 同步，零额外大模型 API 费用：
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## 14 家 AI 平台可视化一键配置

点击右上角 **`⚙️ Settings`（`⌘,`）** 即可可视化选择模型、测试连接并设置默认双语目标语言。所有配置以 `0600` 权限仅保存在本地 `~/.podlocal/config.json`，Web UI 与 CLI 自动共享：

| 分类 | 支持平台 | 说明 |
|---|---|---|
| **100% 免费本地离线** | **Ollama**、**LM Studio**、**vLLM / MLX-LM / llama.cpp** | 零 API Key，数据完全不出本机 |
| **国内友好 / 免费额度** | **DeepSeek**、**硅基流动 SiliconFlow**、**Google Gemini（免费额度）**、**Groq**、**OpenRouter** | 面板内直达 Key 申请页，支持实时测试延迟 |
| **主流闭源与开源云** | **OpenAI**、**Anthropic (Claude)**、**xAI (Grok)**、**Together AI**、**Mistral AI**、**自定义兼容接口** | 各平台独立记忆 Key，页面永不回显明文 |

---

## 支持的播客输入与 11 种导出格式

- **播客输入**：内置 Apple iTunes 播客搜索 + RSS/OPML 自动追更 + **小宇宙**、**Apple Podcasts**、**Spotify**、**Overcast**、**Pocket Casts**、**Castro**、**Substack**、**Podbean**、**Castbox**、**Transistor**、**Buzzsprout**、**Snipd**、**YouTube**、任意含 `JSON-LD`/`<audio>`/`og:audio` 网页与本地音频；弹窗内还提供 **`🎙️ Send to PodLocal`** 浏览器一键采集书签。
- **11 种导出格式**：`obsidian`（YAML + Callout + `[[双链]]`）、`notion-md`（Podwise 紫底 `purple_bg` + Notion MCP/REST）、`readwise-csv` / `readwise-api`、`logseq`（`property::` + 大纲）、`anki`（术语+问答+双语金句 `.tsv` 闪卡）、`tana`（`%%tana%%` `#podcast`）、`markdown`（Bear / Apple Notes / Craft / Capacities 通用清爽版）、`srt` / `vtt` 双语字幕、`html` 单文件离线阅读页、`json`。

---

## Apple Silicon 本地性能实测

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon 本地基准实测 — 56 分钟音频约 42–45 秒处理完成" width="100%" />
</div>

- **Apple Silicon 原生（~75× 实时）**：**Senko CoreML**（Pyannote VAD + CAM++，55:57 音频仅需 **6.13 秒**，零 `HF_TOKEN`，自动回退 Sortformer）+ **MLX `Qwen3-ASR-1.7B-8bit`**（234 段对话 / 20,940 字仅需 **35.91 秒**，对中英混说与多语种表现极佳）。
- **Linux / Windows / Docker 跨平台**：惰性导入架构，自动切换 **`faster-whisper`**（CPU `int8` / CUDA `float16`）。

---

## 姐妹项目

如果你只需要一个**轻量纯净的通用播客 AI Agent Skill**（不含 Web UI / Docker / iOS 客户端，同样支持 15+ 平台输入与 11 种导出），欢迎查看姐妹项目：**[podcast-agent-skill](https://github.com/JinghaoZhao/podcast-agent-skill)**。

---

## 开源协议

[MIT](./LICENSE) —— 如果 PodLocal 帮你省下了每月 $20 的播客订阅费，欢迎点个 ⭐ Star 支持！
