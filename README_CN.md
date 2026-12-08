<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — 开源本地优先 Podwise 平替" width="100%" />

# PodLocal

**开源、本地优先的 Podwise 平替 —— Apple Silicon 约 75× 实时（MLX + CoreML）或 Linux / Windows / Docker（`faster-whisper`）本地运行，将任意播客转化为交互式双语 Web 阅读器、带时间戳溯源的播客问答与可检索逐字稿，零外部转录 API，一键导出 Obsidian / Notion / SRT / HTML。**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: Apple Silicon + Docker](https://img.shields.io/badge/Platform-Apple_Silicon_MLX_%C2%B7_Linux%2FWin_Docker-111827?style=flat-square&logo=docker&logoColor=white)](#快速安装)
[![Engine: MLX + CoreML + faster-whisper](https://img.shields.io/badge/Local_ASR-MLX_%2B_CoreML_%C2%B7_faster--whisper-7C3AED?style=flat-square)](#apple-silicon-本地性能实测)
[![LLM: Ollama / OpenAI / Claude / Agent Skill](https://img.shields.io/badge/Synthesis-Ollama_%C2%B7_OpenAI_%C2%B7_Claude_%C2%B7_Agent_Skill-0EA5E9?style=flat-square)](#四种使用方式)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)

[English](./README.md) | **简体中文**

<h3><a href="https://zhaojinghao.com/podlocal/">🚀 立即在线体验交互式 Demo（零安装，直接体验「播客问答」！）→</a></h3>

</div>

---

**PodLocal** 把完整的 **Podwise** 体验搬到你自己的设备与私有服务器 —— **零月费订阅、零云端语音 API、零 HuggingFace Token、零平台锁定**。

- **全平台运行（`v0.3.0`）**：Apple Silicon 原生 **~75× 实时**（**Senko CoreML + MLX `Qwen3-ASR`**），同时支持 **Linux / Windows / NAS / NVIDIA GPU** 通过 **`docker compose up`**（配合 `--profile ollama` 实现 100% 离线大模型）+ **`faster-whisper`** 自托管部署。
- **单期 & 跨节目播客库问答（`⌘J` / `⌘⇧J` / `podlocal ask`）**：既可针对单期节目提问，也可一键切换「All Episodes」**跨整个播客库检索提问**，每条回答都附带可点击的 **`[MM:SS]`** 时间戳胶囊，点一下即可自动切换节目并将音频精准跳到原话所在秒数。
- **RSS 自动追更与 OPML 导入**：支持从 Apple Podcasts / Overcast / Pocket Casts 一键导入订阅（`podlocal feed import subscriptions.opml`），运行 `podlocal watch`（或在 Web 界面直接管理订阅源），新节目发布自动转录导出。
- **随处导出，数据完全归你**：**Obsidian**（YAML Frontmatter + Callout + `[[双链]]`）、**Notion**（Notion MCP 或直连 REST API）、**SRT / VTT** 双语字幕，以及 **单文件离线 HTML**。

## 交互式 Web 阅读器预览

> **[点击在线体验交互式 Demo →](https://zhaojinghao.com/podlocal/)** *（无需安装，直接在浏览器体验 **Ask This Episode（`⌘J`）** 带时间戳跳转的播客问答、同步音频播放、中英双语 `purple_bg` 紫底切换、折叠思维导图、`⌘K` 跨节目搜索与一键导出 Obsidian/Notion/SRT！）*

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal 交互式 Web 阅读器 — 浅色模式（同步音频播放器 + 中英双语紫底摘要）" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode（⌘J）— 基于逐字稿的播客问答与可点击时间戳溯源" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal 交互式 Web 阅读器 — 深色模式（交互式 2 层思维导图 + 跨节目全文搜索）" width="100%" />
</div>

---

## 四种使用方式

### 1. Docker 自托管（Linux / Windows / NAS / NVIDIA GPU）
无需克隆仓库，直接拉取 GHCR 预构建多架构（`amd64`/`arm64`）镜像一行启动：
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

### 2. 零克隆一行体验（`uvx`）
无需 `git clone`、无需手动建虚拟环境，一行命令立刻在本地启动完整交互式阅读器：
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```
*（若已克隆仓库，直接运行 `podlocal ui --demo` 即可。）*

### 3. 一条命令独立 CLI + RSS 自动追更
单期即时处理，或导入 OPML 开启自动订阅追更：
```bash
# 单期全流程（Apple Silicon 自动走 MLX，Linux/Windows 自动走 faster-whisper）
podlocal run "https://www.xiaoyuzhoufm.com/episode/..." \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html

# RSS / OPML 自动追更
podlocal feed import subscriptions.opml
podlocal watch --once --llm ollama:qwen3:8b --export obsidian,srt

# 跨整个本地播客库提问（命令行 RAG，支持 --llm none 纯离线溯源）
podlocal ask "这些节目里关于本地推理和 Obsidian 笔记沉淀的核心观点是什么？" --llm ollama:qwen3:8b
```

### 4. 作为 AI Agent Skill 使用（零额外大模型 API 费用）
接入 **Antigravity**、**Claude Code**、**Codex** 或 **Cursor**，复用现有 Agent 完成总结翻译与 Notion MCP 同步：
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## 为什么选择 PodLocal？与 Podwise / Snipd / 云端方案对比

| 对比维度 | **PodLocal（开源本地）** | Podwise（SaaS） | Snipd / Castmagic | 自写 Whisper 脚本 |
|---|---|---|---|---|
| **使用成本** | **$0（MIT 开源）** | $15–$20 / 月 | $10–$39 / 月 | 云端语音 + 大模型 API 账单 |
| **处理速度（56 分钟节目）** | **约 42–45 秒（~75× 实时）**（M5 Pro） | 上传 + 云端排队 | 云端等待 | 上传 + 轮询 |
| **运行平台与部署** | **Apple Silicon MLX + Linux/Win Docker（`faster-whisper`）** | 仅云端 | 仅云端 | 通常仅限单平台 |
| **音频隐私** | **100% 本地 / 私有自托管**，绝不上传 | 上传至云端 | 上传至云端 | 上传至第三方 API |
| **Key 与 `HF_TOKEN`** | **零 ASR Key，零 `HF_TOKEN`** | 付费账号 | 付费账号 | OpenAI Key + 受限 `HF_TOKEN` |
| **交互式 Web 阅读器** | 零依赖 **浅/深色 SPA** + 同步播放 + `⌘K` 搜索 | Web / App | 仅 App | 无（仅纯文本） |
| **播客问答（`⌘J`）** | **逐字稿溯源问答 + 点击 `[MM:SS]` 秒跳音频** | 付费会员 | 付费会员 | 无 |
| **RSS / OPML 自动追更** | 内置 **`podlocal feed`** + **`podlocal watch`** + UI 管理 | 内置 | 内置 | 需手写定时脚本 |
| **中英双语 `purple_bg`** | 全部 7 大模块 + 逐段对话紫底双语对照 | 付费会员功能 | 支持有限 | 需手写脚本 |
| **导出与数据主权** | **Obsidian**、**Notion**（MCP/REST）、**SRT/VTT**、**HTML**、**JSON** | Notion / Readwise | Readwise / Notion | 纯文本 |
| **平台支持** | **小宇宙**、**Apple Podcasts**、**Spotify**、**YouTube**、**RSS**、本地音频 | 主流源 | 主流源 | 手动 MP3 |

---

## Apple Silicon 本地性能实测

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon 本地基准实测 — 56 分钟音频约 42–45 秒处理完成" width="100%" />
</div>

- **Apple Silicon 原生模式（`--asr-backend mlx`，macOS arm64 默认）**：
  - **说话人分离**：[`Senko`](https://github.com/narcotic-sh/senko) CoreML Pyannote VAD + CAM++ 声纹模型（Apple 神经网络引擎加速）—— **零 `HF_TOKEN`**，稳健处理片头片尾 BGM（55:57 音频耗时 **6.13 秒**，约 548× 实时；内置纯 MLX Sortformer v2.1 自动回退）。
  - **语音识别（ASR）**：基于 `mlx-audio` 运行 [`mlx-community/Qwen3-ASR-1.7B-8bit`](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit)，按说话轮次批处理解码，对普通话、英文及句中中英混说准确率极高（234 段发言 / 20,940 字耗时 **35.91 秒**，约 93× 实时）。
- **跨平台模式（`--asr-backend faster-whisper`，Linux / Windows / Docker 自动启用）**：
  - 惰性导入架构，在非 macOS arm64 环境自动使用 `faster-whisper`（CPU `int8` / NVIDIA CUDA `float16`），无需任何苹果专属依赖。
- **零额外依赖的 Web UI 与导出引擎**：纯 Python 标准库实现（HTTP `Range` 音频拖拽流式播放、BM25 播客问答溯源、RSS/OPML 管理、Obsidian/Notion/SRT/VTT/HTML 导出），无 Node/npm 构建步骤、无外部前端 CDN 依赖。

---

## 快速安装

### 方案 A：Docker / Docker Compose 自托管（Linux / Windows / NAS / 服务器）

无需克隆仓库，直接通过预构建多架构镜像（`linux/amd64` + `linux/arm64`）启动：

```bash
docker run -p 8765:8765 -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest
```

或使用 `docker-compose.yml`（默认直接拉取 `ghcr.io/jinghaozhao/podlocal:latest`，可选 `--profile ollama` 附带本地 Ollama）：

```bash
git clone https://github.com/JinghaoZhao/podlocal.git
cd podlocal

# 启动 Web 阅读器 + faster-whisper（访问 http://localhost:8765）
docker compose up -d

# 或同时拉起本地 Ollama 容器，实现 100% 离线总结与播客问答：
docker compose --profile ollama up -d
docker compose exec ollama ollama pull qwen3:8b
```

*（所有节目数据持久化保存在 `./episodes`。如需连接宿主机 Ollama，设置环境变量 `OLLAMA_HOST=http://host.docker.internal:11434` 即可。）*

### 方案 B：Apple Silicon 原生安装（~75× 实时 MLX + CoreML）

**零克隆一行启动**（使用 [`uv`](https://docs.astral.sh/uv/getting-started/installation/) 自带的 `uvx`）：

```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```

或克隆仓库用于完整本地 CLI 与开发：

```bash
git clone https://github.com/JinghaoZhao/podlocal.git
cd podlocal

# 通过 Homebrew 安装 uv（其他安装方式见 https://docs.astral.sh/uv/getting-started/installation/）
command -v uv >/dev/null || brew install uv

uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -e .

# 可选扩展：
#   uv pip install --python .venv/bin/python ".[youtube]"   # 启用 YouTube 链接抓取
#   uv pip install --python .venv/bin/python ".[whisper]"   # 安装 faster-whisper 后端
```

*（Apple Silicon 首次转录会自动下载开源 `Qwen3-ASR-1.7B-8bit` MLX 权重约 2 GB 与 Senko CoreML 权重，**无需 HuggingFace Token**。）*

### 浏览器一键采集（书签小工具 Bookmarklet）

在 `podlocal ui` 中点开 **「+ Add Podcast」** 弹窗，将底部的 **`🎙️ Send to PodLocal`** 胶囊拖拽到浏览器书签栏。以后逛 **小宇宙**、**Apple Podcasts**、**Spotify** 或 **YouTube** 播客页时点一下书签，即可自动通过 `/?add=<url>` 预填链接并一键触发本地处理。

### 方案 C：安装为 AI Agent Skill（Antigravity / Claude Code / Codex / Cursor）

```bash
# 通用安装（skills.sh CLI）
npx skills add JinghaoZhao/podlocal -g

# 或指定特定 Agent：
npx skills add JinghaoZhao/podlocal -g -a antigravity
npx skills add JinghaoZhao/podlocal -g -a claude-code
npx skills add JinghaoZhao/podlocal -g -a codex
npx skills add JinghaoZhao/podlocal -g -a cursor
```

---

## CLI 命令行速查

```bash
# 全自动一键流水线（抓取 → 分离+转录 → 总结翻译 → 多格式导出）
podlocal run "<播客链接或本地音频>" \
  --llm auto \
  --asr-backend auto \
  --export obsidian,notion-md,srt,vtt,html

# 分步执行命令
podlocal ingest "<播客链接或本地音频>"
podlocal transcribe episodes/<episode_id> [--asr-backend auto|mlx|faster-whisper] [--backend senko|sortformer]
podlocal synthesize episodes/<episode_id> --llm ollama:qwen3:8b   # 也支持 openai:* / anthropic:*
podlocal export episodes/<episode_id> --format obsidian|notion-md|srt|vtt|html|all

# RSS 订阅与 OPML 自动追更
podlocal feed add "https://feeds.example.com/podcast.xml"
podlocal feed import subscriptions.opml
podlocal feed list
podlocal feed remove <feed_id>
podlocal watch --once --limit 1 --llm ollama:qwen3:8b --export obsidian,srt
podlocal watch --interval 3600 --llm auto --export obsidian

# 启动本地 Web 阅读器
podlocal ui [--host 127.0.0.1] [--port 8765] [--episodes-dir episodes] [--demo] [--no-open]
```

**支持的总结与播客问答模型后端（`--llm`）：**
- **`auto`**：自动检测本地运行中的 Ollama（`OLLAMA_HOST`，默认 `http://localhost:11434`），其次 `OPENAI_API_KEY`、`ANTHROPIC_API_KEY`（未配置大模型时，播客问答会自动降级为纯本地检索溯源回答，仍带可点击 `[MM:SS]` 引用）。
- **`ollama:<model>`**：100% 本地总结（如 `ollama:qwen3:8b`、`ollama:llama3.2`）。
- **`openai:<model>`**：兼容 OpenAI、DeepSeek、OpenRouter、LM Studio、vLLM 与 MLX-LM Server（通过 `OPENAI_API_KEY` + 可选 `OPENAI_BASE_URL`）。
- **`anthropic:<model>`**：直连 Anthropic Messages API（`ANTHROPIC_API_KEY`）。
- **Agent 模式**：不传 `--llm`，直接由 Claude Code / Antigravity / Codex 按 `prompts/podwise_synthesis.md` 生成 `notes.json`。

---

## 多格式导出能力

| 格式 | 参数 | 特性亮点 |
|---|---|---|
| **Obsidian 知识库** | `--export obsidian` | 完整 YAML Frontmatter（`title`、`podcast`、`speakers`、`tags`、`bilingual`）、`> [!summary]` / `> [!tip]` / `> [!quote]` Callout、`[[关键词]]` 术语表、多级列表思维导图、带时间戳双语逐字稿 |
| **Notion（MCP / REST）** | `--export notion-md` | 精准还原 Podwise 紫底 `purple_bg` 排版、`<audio>` / `<toggle>` / `<callout>`、自动转义 KaTeX `$` 与 XML `<`、`≤9,000` 字符智能分块；支持直连 Notion REST API（`NOTION_TOKEN` + `NOTION_DATABASE_ID`） |
| **字幕文件（SRT / VTT）** | `--export srt,vtt` | 带 `[发言人]` 前缀的标准 SubRip 与 WebVTT 字幕，双语模式自动生成第二行中文字幕 |
| **单文件离线 HTML** | `--export html` | 单文件可分享 PodLocal 阅读页，内置浅/深色主题、中英双语切换、可折叠思维导图，零外部 CDN 依赖 |

---

## 自检与测试

```bash
PYTHONPATH=src .venv/bin/python -m unittest discover -s tests -v
PYTHONPATH=src .venv/bin/python -m podcast_pipeline.render_notion_md --self-test
```

---

## 姐妹项目

如果你只需要一个**极简、专注 Notion MCP 的轻量 Agent Skill**（无需 Web UI、Docker 或多格式导出 CLI），欢迎查看姐妹项目：**[podcast-to-notion-skill](https://github.com/JinghaoZhao/podcast-to-notion-skill)**。

---

## 开源协议

[MIT](./LICENSE) —— 如果 PodLocal 帮你省下了每月 $20 的播客转录订阅费，欢迎点个 ⭐ Star 支持！
