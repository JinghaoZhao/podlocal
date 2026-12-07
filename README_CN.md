<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — Apple Silicon 开源本地 Podwise 平替" width="100%" />

# PodLocal

**开源、本地优先的 Podwise 平替 —— 在 Apple Silicon 上约 45 秒将任意播客转化为交互式双语 Web 阅读器、思维导图与可检索逐字稿，零外部转录 API，一键导出 Obsidian / Notion / SRT / HTML。**

[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: Apple Silicon](https://img.shields.io/badge/Apple_Silicon-macOS_M1--M5-111827?style=flat-square&logo=apple&logoColor=white)](#环境要求)
[![Engine: MLX + CoreML](https://img.shields.io/badge/Local_AI-MLX_%2B_CoreML-7C3AED?style=flat-square)](#apple-silicon-本地性能实测)
[![LLM: Ollama / OpenAI / Claude / Agent Skill](https://img.shields.io/badge/Synthesis-Ollama_%C2%B7_OpenAI_%C2%B7_Claude_%C2%B7_Agent_Skill-0EA5E9?style=flat-square)](#三种使用方式)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)

[English](./README.md) | **简体中文**

<h3><a href="https://jinghaozhao.github.io/podlocal/">🚀 立即在线体验交互式 Demo（零安装）→</a></h3>

</div>

---

**PodLocal** 把完整的 **Podwise** 体验搬到你自己的 Mac 本地 —— **零月费订阅、零云端语音 API、零 HuggingFace Token、零平台锁定**。

丢进任意 **小宇宙**、**Apple Podcasts**、**Spotify**、**YouTube**、**RSS** 链接或本地音频，即可获得：
- **本地交互式 Web 阅读器**（`podlocal ui`）—— 悬浮同步音频播放器、点击时间戳秒跳转、浅色/深色主题、`⌘K` 跨节目全文搜索，以及 Podwise 标志性的中英双语 `purple_bg` 紫底切换
- **完整 Podwise 结构化笔记** —— **Summary（内容摘要）**、**Takeaways（核心要点）**、**Q&A（深度问答）**、**Keywords（术语表）**、**Highlights（带时间戳金句）**、**可折叠 2 层 Mindmap** 与 **分章节分说话人逐字稿**
- **随处导出，数据完全归你** —— **Obsidian**（YAML Frontmatter + Callout + `[[双链]]`）、**Notion**（Notion MCP 或直连 REST API）、**SRT / VTT** 双语字幕，以及 **单文件离线 HTML**

## 交互式 Web 阅读器预览

> **[点击在线体验交互式 Demo →](https://jinghaozhao.github.io/podlocal/)** *（无需安装，直接在浏览器体验点击时间戳跳转音频、中英双语 `purple_bg` 切换、折叠思维导图、`⌘K` 全文搜索与一键导出 Obsidian/Notion/SRT！）*

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal 交互式 Web 阅读器 — 浅色模式（同步音频播放器 + 中英双语紫底摘要）" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal 交互式 Web 阅读器 — 深色模式（交互式 2 层思维导图 + 跨节目全文搜索）" width="100%" />
</div>

---

## 三种使用方式

### 1. 2 秒本地启动交互式 Demo
无需下载任何大模型权重，立刻在浏览器预览完整 PodLocal 界面：
```bash
podlocal ui --demo
```

### 2. 一条命令独立运行 CLI（无需依赖 AI Agent）
本地约 75× 实时完成说话人分离与语音识别，配合 **Ollama / OpenAI 兼容接口 / Anthropic** 生成双语笔记并导出多格式：
```bash
podlocal run "https://www.xiaoyuzhoufm.com/episode/..." \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html
```

### 3. 作为 AI Agent Skill 使用（零额外大模型 API 费用）
直接接入 **Antigravity**、**Claude Code**、**Codex** 或 **Cursor**，复用现有 Agent 完成总结翻译与 Notion MCP 同步：
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## 为什么选择 PodLocal？与 Podwise / Snipd / 云端方案对比

| 对比维度 | **PodLocal（开源本地）** | Podwise（SaaS） | Snipd / Castmagic | 自写 Whisper 脚本 |
|---|---|---|---|---|
| **使用成本** | **$0（MIT 开源）** | $15–$20 / 月 | $10–$39 / 月 | 云端语音 + 大模型 API 账单 |
| **处理速度（56 分钟节目）** | **约 42–45 秒（~75× 实时）**（M5 Pro） | 上传 + 云端排队 | 云端等待 | 上传 + 轮询 |
| **音频隐私** | **100% 本地处理**，绝不上传 | 上传至云端 | 上传至云端 | 上传至第三方 API |
| **Key 与 `HF_TOKEN`** | **零 ASR Key，零 `HF_TOKEN`** | 付费账号 | 付费账号 | OpenAI Key + 受限 `HF_TOKEN` |
| **交互式 Web 阅读器** | 内置零依赖 **浅/深色 SPA** + 同步播放 + `⌘K` 搜索 | Web / App | 仅 App | 无（仅纯文本） |
| **中英双语 `purple_bg`** | 全部 7 大模块 + 逐段对话紫底双语对照 | 付费会员功能 | 支持有限 | 需手写脚本 |
| **导出与数据主权** | **Obsidian**、**Notion**（MCP/REST）、**SRT/VTT**、**HTML**、**JSON** | Notion / Readwise | Readwise / Notion | 纯文本 |
| **总结模型灵活性** | **Ollama**（本地）、**OpenAI/DeepSeek/LM Studio**、**Anthropic** 或 **Agent Skill** | 封闭云端模型 | 封闭云端模型 | 单一接口 |
| **平台支持** | **小宇宙**、**Apple Podcasts**、**Spotify**、**YouTube**、**RSS**、本地音频 | 主流源 | 主流源 | 手动 MP3 |

---

## Apple Silicon 本地性能实测

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon 本地基准实测 — 56 分钟音频约 42–45 秒处理完成" width="100%" />
</div>

- **说话人分离（Speaker Diarization）**：[`Senko`](https://github.com/narcotic-sh/senko) CoreML Pyannote VAD + CAM++ 声纹模型（Apple 神经网络引擎加速）—— **零 `HF_TOKEN`**，稳健处理片头片尾 BGM（55:57 音频耗时 **6.13 秒**，约 548× 实时；内置纯 MLX Sortformer v2.1 自动回退）。
- **语音识别（ASR）**：基于 `mlx-audio` 运行 [`mlx-community/Qwen3-ASR-1.7B-8bit`](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit)，按说话轮次批处理解码，对普通话、英文及句中中英混说准确率极高（234 段发言 / 20,940 字耗时 **35.91 秒**，约 93× 实时）。
- **零额外依赖的 Web UI 与导出引擎**：纯 Python 标准库实现（支持 HTTP `Range` 音频拖拽流式播放、Obsidian/Notion/SRT/VTT/HTML 导出），无 Node/npm 构建步骤、无外部前端 CDN 依赖。

---

## 快速安装

### 环境要求
- **Apple Silicon Mac**（M1 / M2 / M3 / M4 / M5，建议 16 GB 及以上统一内存）
- **Python 3.11–3.13**（通过 [`uv`](https://docs.astral.sh/uv/getting-started/installation/) 自动管理）

### 安装步骤

```bash
git clone https://github.com/JinghaoZhao/podlocal.git
cd podlocal

# 通过 Homebrew 安装 uv（其他安装方式见 https://docs.astral.sh/uv/getting-started/installation/）
command -v uv >/dev/null || brew install uv

uv venv .venv --python 3.12
uv pip install --python .venv/bin/python -e .

# 可选：启用 YouTube 链接抓取
uv pip install --python .venv/bin/python ".[youtube]"
```

*（首次转录会自动下载开源 `Qwen3-ASR-1.7B-8bit` MLX 权重约 2 GB 与 Senko CoreML 权重，**无需 HuggingFace Token**。）*

### 立即上手

```bash
# 1. 无需下载模型，2 秒体验本地交互式阅读器
.venv/bin/podlocal ui --demo

# 2. 一条命令抓取、转录、Ollama 总结并导出 Obsidian + Notion + SRT + HTML
.venv/bin/podlocal run "https://www.xiaoyuzhoufm.com/episode/..." \
  --llm ollama:qwen3:8b \
  --export obsidian,notion-md,srt,vtt,html

# 3. 启动本地播客知识库 Web UI，浏览与全文搜索已处理节目
.venv/bin/podlocal ui
```

### 安装为 AI Agent Skill（可选）

```bash
# 通用安装（skills.sh CLI — 支持 Antigravity、Claude Code、Codex、Cursor 等）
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
  --export obsidian,notion-md,srt,vtt,html \
  --backend senko

# 分步执行命令
podlocal ingest "<播客链接或本地音频>"
podlocal transcribe episodes/<episode_id> [--backend senko|sortformer]
podlocal synthesize episodes/<episode_id> --llm ollama:qwen3:8b   # 也支持 openai:* / anthropic:*
podlocal export episodes/<episode_id> --format obsidian|notion-md|srt|vtt|html|all

# 启动本地 Web 阅读器
podlocal ui [--host 127.0.0.1] [--port 8765] [--episodes-dir episodes] [--demo] [--no-open]
```

**支持的总结模型后端（`--llm`）：**
- **`auto`**：自动检测本地运行中的 Ollama（`OLLAMA_HOST`，默认 `http://localhost:11434`），其次 `OPENAI_API_KEY`、`ANTHROPIC_API_KEY`。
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

如果你只需要一个**极简、专注 Notion MCP 的轻量 Agent Skill**（无需 Web UI 和多格式导出 CLI），欢迎查看姐妹项目：**[podcast-to-notion-skill](https://github.com/JinghaoZhao/podcast-to-notion-skill)**。

---

## 开源协议

[MIT](./LICENSE) —— 如果 PodLocal 帮你省下了每月 $20 的播客转录订阅费，欢迎点个 ⭐ Star 支持！
