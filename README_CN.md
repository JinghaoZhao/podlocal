<div align="center">

<img src="./assets/social-preview.png" alt="PodLocal — 开源 AI 原生本地播客客户端与知识库" width="100%" />

# PodLocal

**开源、AI 原生本地播客客户端与知识库（Podwise / Snipd 本地平替）—— 内置全网播客搜索与 RSS 追更、本地 Ollama 与多家 OpenAI 兼容平台可视化一键配置、9 种目标语言双语精读、跨节目知识库问答，以及 11 种笔记/卡片导出。**

[![CI](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml/badge.svg)](https://github.com/JinghaoZhao/podlocal/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-emerald?style=flat-square)](./LICENSE)
[![Platform: macOS · Linux · Docker · iOS](https://img.shields.io/badge/Platform-macOS_App_%C2%B7_Linux%2FWin_Docker_%C2%B7_iOS-111827?style=flat-square&logo=apple&logoColor=white)](#下载与运行)
[![Local ASR: MLX + CoreML + faster-whisper](https://img.shields.io/badge/Local_ASR-MLX_%2B_CoreML_%C2%B7_faster--whisper-7C3AED?style=flat-square)](#apple-silicon-本地性能实测)
[![AI: 本地 Ollama 与 OpenAI 兼容平台](https://img.shields.io/badge/AI_Providers-本地_Ollama_%2B_OpenAI_兼容平台-0EA5E9?style=flat-square)](#可视化-ai-平台一键配置)
[![iOS TestFlight 公测](https://img.shields.io/badge/iOS_公测-加入_TestFlight-007AFF?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AHvpt3Fr)
[![Raycast 官方脚本库收录](https://img.shields.io/badge/Raycast-官方_Script_Commands-FF6363?style=flat-square&logo=raycast&logoColor=white)](https://github.com/raycast/script-commands/tree/master/commands/media/podlocal)
[![Featured in: open-source-mac-os-apps (52k★)](https://img.shields.io/badge/Featured_in-open--source--mac--os--apps_(52k★)-10B981?style=flat-square&logo=apple)](https://github.com/serhii-londar/open-source-mac-os-apps)
[![Featured in: agentic-awesome-skills (51k★)](https://img.shields.io/badge/Featured_in-agentic--awesome--skills_(51k★)-059669?style=flat-square&logo=github)](https://github.com/sickn33/agentic-awesome-skills/blob/main/skills/podcast-local-notes/SKILL.md)
[![Official MCP Registry](https://img.shields.io/badge/MCP_Registry-io.github.JinghaoZhao%2Fpodlocal-4F46E5?style=flat-square)](https://registry.modelcontextprotocol.io/v0.1/servers?search=podlocal)
[![PodLocal MCP Server](https://glama.ai/mcp/servers/JinghaoZhao/podlocal/badges/score.svg)](https://glama.ai/mcp/servers/JinghaoZhao/podlocal)
[![GitHub stars](https://img.shields.io/github/stars/JinghaoZhao/podlocal?style=flat-square&logo=github&color=f59e0b)](https://github.com/JinghaoZhao/podlocal/stargazers)
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-jinghaozhao-podlocal-57a20d84/badge.svg)](https://www.tensorblock.co/mcp/servers/github-jinghaozhao-podlocal-57a20d84)


[English](./README.md) | **简体中文** | [日本語](./README_JA.md) | [한국어](./README_KO.md)

<h3><a href="https://podlocal.madvincent.app/demo/">🚀 在线查看真实笔记示例（零安装）</a> &nbsp;·&nbsp; <a href="https://testflight.apple.com/join/AHvpt3Fr">📱 加入 iOS / macOS 公测（TestFlight）→</a></h3>

</div>

---

**PodLocal** 把完整的 **Podwise / Snipd** 体验搬到你自己的设备与私有服务器 —— **零月费订阅、零云端语音 API、零 HuggingFace Token、零平台锁定**。

### `v0.6.1` 全新升级亮点

- **全平台原生独立安装包（零安全拦截、不弹浏览器）**：提供苹果开发者公证的通用版 **`PodLocal-macOS-Universal.dmg`**（Apple Silicon + Intel）、**Windows `.exe`**、**Linux `.AppImage` / `.deb`**（内置 Qt6）、**iOS / macOS TestFlight 公测**（[**立即加入 →**](https://testflight.apple.com/join/AHvpt3Fr)）、一行 `install.sh`、零克隆 `uvx` 与多架构 **Docker**（`linux/amd64` + `linux/arm64` + `--profile ollama`）。
- **全平台零 Token 说话人分离**：Apple Silicon 原生 CoreML **Senko** + Linux/Windows/Docker 端 **sherpa-onnx**（Pyannote 3.0 ONNX + 3D-Speaker ERes2Net），全程零 `HF_TOKEN`。
- **Obsidian 桥接插件（`main` 手动安装）、Raycast 官方仓库收录 & Apple Shortcuts**：仓库 `main` 分支内置零依赖 Obsidian 插件（[`integrations/obsidian-podlocal/`](integrations/obsidian-podlocal/)，手动复制三件套安装，桌面端与手机端通用：支持同步笔记入库、在 Obsidian 内直投链接入队与光标处插入 `[MM:SS]` 引用问答；双笔记分离逐字稿需配合更新版 `main` / 最新 Docker 服务端，连接 `v0.6.1` 服务端时请先关闭分离逐字稿使用单文件导出），另有两条脚本命令获 [**Raycast 官方 `raycast/script-commands` 仓库收录（`commands/media/podlocal`）**](https://github.com/raycast/script-commands/tree/master/commands/media/podlocal)（在 Raycast 设置中手动添加脚本目录并运行 `podlocal ui` 服务即可使用，本仓亦保留 `integrations/raycast/`），配合 Siri 快捷指令可随时入队或检索原话。
- **内置播客搜索 + 全平台输入**：在界面内直接搜索全球与中文播客（`🔍 Discover` 或 `podlocal search "硅谷101"`）、导入 OPML 开启 `podlocal watch` 自动追更，同时支持 **小宇宙、Apple Podcasts、Spotify、Overcast、Pocket Casts、Castro、Substack、Podbean、Castbox、Transistor、Buzzsprout、Snipd、YouTube、RSS 及本地音频**。
- **可视化 AI 平台一键配置（`⚙️ Settings` / `⌘,`）**：无需手改环境变量，点选即可切换 **Ollama（免费本地）、DeepSeek、硅基流动 SiliconFlow（国内友好免费额度）、Google Gemini（免费额度）、Groq、OpenRouter（450+ 模型）、OpenAI、xAI (Grok)、Together AI、Mistral、LM Studio、vLLM/MLX-LM、自定义接口**（Web/CLI 端含自定义接口共 13 项预设，iOS/macOS 原生端共 9 项预设），内置免费 Key 申请入口与 **实时「测试连接」**。（*注：PodLocal 从源码提交 `366e3c7` 起移除内置 Claude 预设；`v0.6.1` 正式版发布早于此变更。*）
- **9 种语言通用双语精读（`--target-lang`）**：英文播客自动呈现 Podwise 标志性的 **紫底 `purple_bg` 中英双语对照**，同样支持翻译为 **日本語、한국어、Español、Français、Deutsch、Português、English** 或纯单语模式（`none`）。
- **11 种主流知识库与学习格式导出**：**Obsidian**、**Notion（MCP + REST API）**、**Readwise（API + CSV）**、**Logseq**、**Tana Paste**、**Anki 闪卡（`.tsv`）**、**通用 Markdown（Bear / Apple Notes / Craft / Capacities）**、**SRT / VTT 双语字幕**、**单文件离线 HTML** 与 **JSON**。
- **单期问答（`⌘J`）+ 跨节目知识库问答（`⌘⇧J` / `podlocal ask`）**：严格基于原逐字稿溯源回答，附带可点击的 **`[MM:SS]`** 时间戳胶囊，点一下即可把音频精准跳到原话所在秒数。

---

## 交互式 Web 阅读器预览

> **[点击打开真实可播放的示例笔记 →](https://podlocal.madvincent.app/demo/)** *（零安装，直接在浏览器体验完整内置双语单集笔记、点击 `[MM:SS]` 时间戳音频跳转、中英双语紫底切换、折叠思维导图、离线关键词溯源搜索与一键下载 `.md` / `notes.json`！）*

<div align="center">
  <img src="./assets/podlocal-demo.gif" alt="PodLocal 动态演示 — 交互式双语阅读器、跨期播客库问答（⌘J）时间戳溯源与深色模式" width="100%" />
</div>

<details>
<summary>展开查看高清大图（浅色双语阅读器 · Ask This Episode · 深色思维导图）</summary>

<div align="center">
  <img src="./assets/webui-reader.png" alt="PodLocal 交互式 Web 阅读器 — 浅色模式（同步音频播放器 + 中英双语紫底摘要）" width="100%" />
  <br /><br />
  <img src="./assets/webui-ask.png" alt="PodLocal Ask This Episode（⌘J）— 基于逐字稿的播客问答与可点击时间戳溯源" width="100%" />
  <br /><br />
  <img src="./assets/webui-dark.png" alt="PodLocal 交互式 Web 阅读器 — 深色模式（交互式 2 层思维导图 + 跨节目全文搜索）" width="100%" />
</div>

</details>

---

## 为什么选择 PodLocal？（与主流工具客观对比）

| 核心能力 | **PodLocal (MIT 开源)** | **Podwise** | **Snipd** | **MacWhisper** |
| --- | --- | --- | --- | --- |
| **价格** | **免费开源（MIT，本地处理零费用）** | 官网月付 Standard \$9.90 / Pro \$19.90 | 有免费版 · Premium 官网月付 \$11.99（各地区价格可能不同） | 免费版 / Pro 买断 |
| **本地转写速度** | **75× 实时 Apple Silicon MLX + CoreML** · Linux/Win `faster-whisper` · iPhone 端侧 Apple Speech | 仅云端 | 仅云端 | 本地 Whisper（仅 macOS） |
| **零 `HF_TOKEN` 说话人分离** | **开箱即用**（CoreML Senko + `sherpa-onnx`） | 云端 | 云端 | 仅 Pro 版 |
| **AI 笔记与问答隐私** | **Mac/Linux/Docker 支持 100% 本地 Ollama**；iPhone 端支持连自托管或自配免费/付费 OpenAI 兼容 API Key | 云端 | 云端 | 仅基础摘要 |
| **跨期播客库问答（`⌘⇧J`）** | **内置**（离线 BM25 + LLM，点击 `[MM:SS]` 秒跳原声） | 有限 | 部分支持 | 不支持 |
| **9 语种双语精读** | **内置**（紫底中英/日/韩/西/法/德/葡对照） | 主打中英 | 不支持 | 仅翻译文本 |
| **知识库导出** | **11 种格式**（Obsidian / Notion / Readwise / Logseq / Tana / Anki / SRT / HTML / JSON） | Notion / Readwise | Readwise / Notion / Obsidian | 纯文本 / SRT / VTT |
| **支持平台** | **macOS · Windows · Linux · Docker · iOS TestFlight** | Web / 移动端 | iOS / Android | 仅 macOS |

---

## 下载与运行

### 1. 原生桌面安装包（独立窗口，零安全拦截）
前往最新 [GitHub Release](https://github.com/JinghaoZhao/podlocal/releases/latest) 直接下载对应平台安装包：
- **macOS (Apple Silicon & Intel)**：[`PodLocal-macOS-Universal.dmg`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-macOS-Universal.dmg)（原生 SwiftUI 通用应用，已获苹果 Developer ID 签名与公证，双击即用不弹浏览器）
- **iOS / iPadOS / macOS 公测**：[加入 Apple TestFlight →](https://testflight.apple.com/join/AHvpt3Fr)
- **Windows (x64)**：[`PodLocal-Windows-x64-Setup.exe`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-Windows-x64-Setup.exe)（独立桌面窗口，免装 Python）
- **Linux (x86_64)**：[`.AppImage`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-x86_64.AppImage) · [`.deb`](https://github.com/JinghaoZhao/podlocal/releases/latest/download/PodLocal-Linux-x86_64.deb)（内置 Qt6 独立窗口，兼容 Ubuntu 22.04+）

### 2. 零克隆一行体验（`uvx` — macOS / Linux）
无需 `git clone`、无需手动建虚拟环境，一行命令立刻在本地体验完整阅读器：
```bash
uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo
```
或运行仓库自带的 [`install.sh`](./install.sh) 永久安装 `podlocal` 命令（自动在 Apple Silicon 安装 MLX，在 Linux/Intel 安装 `faster-whisper`）：
```bash
git clone https://github.com/JinghaoZhao/podlocal.git && cd podlocal && bash install.sh
```

### 3. Docker 自托管（Linux / Windows / NAS — [完整自部署与 Tailscale 指南](https://podlocal.madvincent.app/zh/docker-zibushu-boke/)）
无需克隆仓库，直接拉取 GHCR 预构建多架构（`linux/amd64` + `linux/arm64`）镜像启动（局域网或 Tailscale 访问建议通过 `-e PODLOCAL_API_TOKEN=...` 开启 Bearer / Basic 鉴权）：
```bash
docker run -p 127.0.0.1:8765:8765 -e PODLOCAL_API_TOKEN="替换为随机口令" -v ./episodes:/data/episodes ghcr.io/jinghaozhao/podlocal:latest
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

### 5. 作为 AI Agent Skill 使用（Antigravity / Codex / Cursor / Windsurf）
复用你现有的 AI Coding Agent 完成总结翻译与 Notion MCP 同步，零额外大模型 API 费用：
```bash
npx skills add JinghaoZhao/podlocal -g
```

---

## 开放与开发者友好的 AI 平台可视化配置

> **关于移除 Anthropic / Claude 支持的说明（`366e3c7`+）**：鉴于近期 Anthropic 对开发者账号的严苛封锁，以及在底层研究领域实施“对内豁免、对外拦截降级”的双标限制，PodLocal 从源码提交 [`366e3c7`](https://github.com/JinghaoZhao/podlocal/commit/366e3c7) 起已移除内置 Anthropic / Claude 预设（`v0.6.1` 正式版发布早于此变更；当前主分支 Web/CLI 含自定义接口共 13 项预设，iOS/macOS 原生端共 9 项预设），坚定转向 **100% 本地开源权重（`Ollama`、`LM Studio`、`vLLM`、`MLX-LM`）** 与对开发者开放友好的模型生态。

点击右上角 **`⚙️ Settings`（`⌘,`）** 即可可视化选择模型、测试连接并设置默认双语目标语言。所有配置以 `0600` 权限仅保存在本地 `~/.podlocal/config.json`，Web UI 与 CLI 自动共享：

| 分类 | 支持平台 | 说明 |
|---|---|---|
| **100% 免费本地离线** | **Ollama**、**LM Studio**、**vLLM / MLX-LM / llama.cpp** | 零 API Key，数据完全不出本机 |
| **国内友好 / 免费额度** | **DeepSeek**、**硅基流动 SiliconFlow**、**Google Gemini（免费额度）**、**Groq**、**OpenRouter** | 面板内直达 Key 申请页，支持实时测试延迟 |
| **主流云端与开源模型服务** | **OpenAI**、**xAI (Grok)**、**DeepSeek**、**Together AI**、**Mistral AI**、**自定义兼容接口** | 各平台独立记忆 Key，页面永不回显明文 |

---

## 支持的播客输入与 11 种导出格式

- **播客输入**：内置 Apple iTunes 播客搜索 + RSS/OPML 自动追更 + **小宇宙**、**Apple Podcasts**、**Spotify**、**Overcast**、**Pocket Casts**、**Castro**、**Substack**、**Podbean**、**Castbox**、**Transistor**、**Buzzsprout**、**Snipd**、**YouTube**、任意含 `JSON-LD`/`<audio>`/`og:audio` 网页与本地音频；弹窗内还提供 **`🎙️ Send to PodLocal`** 浏览器一键采集书签。
- **11 种导出格式**：`obsidian`（YAML + Callout + `[[双链]]`，主分支 CLI 支持 `--obsidian-split-transcript` 将逐字稿单独保存到 `Transcripts/` 文件夹，方便在 Obsidian 设置中手动排除该目录）、`notion-md`（Podwise 紫底 `purple_bg` + Notion MCP/REST）、`readwise-csv` / `readwise-api`、`logseq`（`property::` + 大纲）、`anki`（术语+问答+双语金句 `.tsv` 闪卡）、`tana`（`%%tana%%` `#podcast`）、`markdown`（Bear / Apple Notes / Craft / Capacities 通用清爽版）、`srt` / `vtt` 双语字幕、`html` 单文件离线阅读页、`json`。

---

## Apple Silicon 本地性能实测

<div align="center">
  <img src="./assets/benchmark.png" alt="PodLocal Apple Silicon 本地基准实测 — 56 分钟音频约 42–45 秒处理完成" width="100%" />
</div>

- **Apple Silicon 原生（~75× 实时）**：**Senko CoreML**（Pyannote VAD + CAM++，55:57 音频仅需 **6.13 秒**，零 `HF_TOKEN`，自动回退 Sortformer）+ **MLX `Qwen3-ASR-1.7B-8bit`**（234 段对话 / 20,940 字仅需 **35.91 秒**，对中英混说与多语种表现极佳）。
- **Linux / Windows / Docker 跨平台**：惰性导入架构，自动切换 **`faster-whisper`**（CPU `int8` / CUDA `float16`）。

---

## MCP 服务器（`podlocal mcp` — 支持 Cursor、Windsurf、Raycast、Codex 与 AI 代理）

PodLocal 原生内置零依赖 **Model Context Protocol (MCP)** 标准输入输出（STDIO）服务器（`podlocal mcp` / `podlocal-mcp`），提供 6 个带完整安全注解的本地工具：`search_podcasts`（搜索 Apple Podcasts / 预览 RSS 单集）、`list_episodes`（读取本地播客库）、`get_episode_notes`（读取 7 段式结构化笔记与逐字稿）、`ask_podcast_library`（跨全库带 `[HH:MM:SS]` 时间戳引用问答）、`transcribe_podcast`（小宇宙 / Apple Podcasts / Spotify / YouTube / RSS 等 15+ 平台本地 75× 实时 MLX + CoreML 说话人分离转写与 9 语种双语笔记合成，无需 `HF_TOKEN`）、`export_episode_notes`（导出 Obsidian 含 `--obsidian-split-transcript` 原文分仓、Notion、Readwise、Anki、SRT 等 11 种格式）。

在 `.cursor/mcp.json` 或 `.mcp.json` 中添加（请将 `--episodes-dir` 设为存放各集子文件夹的资料库根目录，例如单集文件在 `episodes/ep-01/notes.json` 时请选择 `episodes/`；完整参数与本机排查见 **[中文 MCP 配置手册](https://podlocal.madvincent.app/zh/mcp/)**）：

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

---

## 技术原理专栏与实测反馈

- **中英文工程技术专栏（[全部文章](https://podlocal.madvincent.app/blog/)）**：
  - [不用 HuggingFace Token，在 Apple Silicon 上把 56 分钟播客转写与说话人分离压进 45 秒](https://podlocal.madvincent.app/blog/apple-silicon-75x-podcast-mlx-zh/)（[English](https://podlocal.madvincent.app/blog/apple-silicon-coreml-mlx-podcast-diarization/)）
  - [不用第三方 MCP SDK，仅靠 Python 标准库实现本地播客知识库 STDIO MCP 服务](https://podlocal.madvincent.app/blog/local-podcast-stdio-mcp-server-zh/)（[English](https://podlocal.madvincent.app/blog/local-podcast-mcp-server-claude-cursor/)）
  - [三万字播客逐字稿为什么会拖垮笔记库检索：Obsidian 双文件拆分与无向量库本地 BM25 时间戳问答](https://podlocal.madvincent.app/blog/obsidian-split-transcript-bm25-rag-zh/)（[English](https://podlocal.madvincent.app/blog/obsidian-split-transcript-local-bm25-rag/)）
  - [打包绿灯却启动即崩：AppImageHub `#13582` 的三次 Linux 兼容性排障与 345 MB 体积取舍](https://podlocal.madvincent.app/blog/linux-appimage-qt-compatibility-zh/)（[English](https://podlocal.madvincent.app/blog/linux-appimage-qt-compatibility-case-study/)）
  - [不切窗口把播客送进队列、回头按原话检索：两条脚本获 Raycast 官方脚本仓库收录的设计与非登录 Shell 边界（`#1053`）](https://podlocal.madvincent.app/blog/raycast-script-commands-macos-podcast-zh/)（[English](https://podlocal.madvincent.app/blog/raycast-script-commands-non-login-shell-case-study/)）
- **真实播客工作流反馈**：如果你用自己的播客单集跑过转写、`[MM:SS]` 原声核对或 Obsidian / Notion / MCP 导出，欢迎在 **[GitHub Discussions `#9`](https://github.com/JinghaoZhao/podlocal/discussions/9)** 记录体感或兼容性问题（无需提供私人音频或笔记原文）。

---

## 姐妹项目

如果你只需要一个**轻量纯净的通用播客 AI Agent Skill**（不含 Web UI / Docker / iOS 客户端，同样支持 15+ 平台输入与 11 种导出），欢迎查看姐妹项目：**[podcast-agent-skill](https://github.com/JinghaoZhao/podcast-agent-skill)**。

---

## 开源协议

[MIT](./LICENSE) —— 如果 PodLocal 对你的播客精读与知识沉淀有帮助，欢迎点个 ⭐ Star 支持！
