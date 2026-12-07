<table-of-contents color="gray" />

## Summary

本期《硬件与算法》围绕端侧语音识别与本地大模型推理展开实战复盘。林舟与陈默拆解了为什么 8-bit 量化后的小参数语音模型在统一内存架构上已经能跑出媲美云端 API 的准确率，并分享了一套零订阅费的“本地转写 → Ollama 结构化 → Obsidian 双链归档”个人知识闭环。

## Takeaways

- 在日常访谈与技术播客场景中，本地 1.7B–8B 量化模型已越过可用阈值，隐私与响应速度成为最大护城河。
- Obsidian YAML Frontmatter 与双向链接让播客知识点能直接融入个人长期研究网络，而不再沉睡在播放器收藏夹里。
- 全链路纯标准库工具链极大降低了维护成本，让个人知识流水线可以稳定运行数年而无需反复修依赖。

## Q&A

Q: 本地跑 Ollama 总结一小时播客需要多大内存的 Mac？

> A: 使用 Qwen3-8B 或 Llama-3.2 4-bit 量化模型时，16 GB 统一内存的 MacBook 就能流畅完成分段总结与结构化抽取；32 GB 及以上内存则可开启更长上下文窗口一次吞下整期逐字稿。

## Keywords

<table header-column="true">
<tr><td>Ollama</td><td>轻量级本地大模型运行引擎，提供兼容 OpenAI 的本地 HTTP 接口。</td></tr>
<tr><td>Obsidian</td><td>基于本地 Markdown 文件夹的双向链接知识库软件，支持 YAML 属性与 Callout 语法。</td></tr>
</table>

## Highlights

<callout icon="💡" color="gray_bg">
<span color="gray">(00:08:30)<br /></span>只有当每期播客的笔记变成你本地文件夹里的 Markdown，知识才真正开始产生复利。
</callout>

## Mindmap

<toggle>
端侧推理与本地知识闭环

<toggle>
端侧音频 AI 拐点

- 统一内存带宽释放高吞吐量化推理
- 中英夹杂技术词识别准确度大幅提升
</toggle>

<toggle>
Ollama + Obsidian 工作流

- 一键导出带 YAML 与 Callout 的 Obsidian 笔记
- 跨节目全文检索直达原始音频时间戳
</toggle>
</toggle>

## Transcript

### 为什么 2026 年是端侧音频 AI 的拐点

<callout icon="📝">
<span color="gray">(00:00:00)<br /></span>回顾语音模型量化与 Apple Silicon 统一内存如何让端侧转写速度突破几十倍实时。
</callout>

<b><u>林舟:<br /></u></b>欢迎来到《硬件与算法》第 42 期。今天我们聊聊怎么把每天听的播客真正沉淀成可检索的本地知识资产。

<b><u>陈默:<br /></u></b>只有当每期播客的笔记变成你本地文件夹里的 Markdown，知识才真正开始产生复利。MLX 让我们在笔记本上几十分钟音频几十秒就能转完。

---

### 用 Ollama + Obsidian 打造永久离线知识库

<callout icon="📝">
<span color="gray">(00:20:40)<br /></span>演示如何把本地结构化笔记无缝同步到 Obsidian Vault，并用全文检索串联多期观点。
</callout>

<b><u>陈默:<br /></u></b>在 16 GB 内存的 MacBook 上用 Ollama 跑 8B 量化模型做结构化提炼，再导出成带 YAML 属性和时间戳高亮的 Obsidian 文档，整套流程完全免费且离线可控。
