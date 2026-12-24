# PodLocal Obsidian 插件（桌面端与手机端通用）

零第三方依赖的 Obsidian 桥接插件，直接连接本机（`http://127.0.0.1:8765`）或局域网 / Tailscale（`http://100.x.y.z:8765`）上运行的 [PodLocal](https://github.com/JinghaoZhao/podlocal) 服务端。

## 核心功能

1. **一键把已处理播客同步进当前 Vault（默认开启双文件逐字稿拆分）**：
   - 自动写入原生 Obsidian Markdown（YAML 属性头、折叠 Callout、`[[双链术语表]]`、思维导图与提及书单工具）。
   - **双文件拆分模式（默认开启）**：精炼笔记写入 `Podcasts/<slug>.md`，两三万字完整带说话人 `[MM:SS]` 逐字稿单独写入 `Podcasts/Transcripts/<slug>-transcript.md` 并通过双向链接关联，避免长逐字稿淹没日常全文搜索。（如需排除逐字稿目录搜索干扰，可在 Obsidian **设置 → 文件与链接 → 已排除文件** 中手动添加 `/^Podcasts\/Transcripts\//`。）
2. **在 Obsidian 内直接投递播客链接入队**：
   - 无需切出笔记窗口，粘贴小宇宙、Apple Podcasts、Spotify、YouTube 或 RSS 单集链接即可投递给本机或 NAS 上的 PodLocal 队列跑转写与双语提炼。
3. **跨全库检索并在光标处插入 `[MM:SS]` 原话引用块**：
   - 支持调用服务端大模型（如本地 Ollama）生成带时间戳的综合回答，或切换纯本地中英双字切分 BM25 模式（`llm="none"`）直接把带说话人与 `[MM:SS]` 时间戳的原话摘录插进当前笔记光标位置。
4. **桌面端与手机端 Obsidian 通用**：
   - 基于 Obsidian 原生 `requestUrl` 接口通信（无浏览器跨域拦截），原生兼容 `PODLOCAL_API_TOKEN`（`--api-token`）Bearer 口令鉴权（`main@eaa1731+`）。

## 30 秒安装步骤

将本目录下的三个插件文件拷入你的笔记库 `.obsidian/plugins/podlocal-bridge/` 目录：

```bash
mkdir -p "/你的笔记库路径/.obsidian/plugins/podlocal-bridge"
cp integrations/obsidian-podlocal/{manifest.json,main.js,styles.css} \
  "/你的笔记库路径/.obsidian/plugins/podlocal-bridge/"
```

打开 **Obsidian 设置 → 第三方插件**，刷新列表并启用 **PodLocal**，同时确保本机或自部署主机已运行 `podlocal ui`（`main` 分支或最新 `ghcr.io/jinghaozhao/podlocal:latest` 镜像）。

> **分发方式与版本范围说明**：PodLocal Bridge `0.1.0` 目前在 `main` 分支提供手动复制三件套（`manifest.json`、`main.js`、`styles.css`）的安装说明，尚未发布独立仓库的 BRAT 安装包或进入 Obsidian 官方插件目录（`community.obsidian.md`）。双笔记逐字稿拆分需要支持 `?split=1` 接口的更新版服务端（当前 `main` 分支或最新 `ghcr.io/jinghaozhao/podlocal:latest` 镜像）；连接 `v0.6.1` 服务端时，请先关闭分离逐字稿开关以使用单文件导出（若旧服务端直接返回单文件 Markdown，插件也会自动回退保存单文件而不会写出空文件）。
