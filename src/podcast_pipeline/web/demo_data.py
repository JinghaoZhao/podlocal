"""Built-in demo episodes and synthesized WAV audio for Local Podwise `--demo` mode.

Zero external dependencies and zero copyrighted media:
- Provides a flagship bilingual (`en_bilingual`) demo episode plus a secondary
  Mandarin single-language episode so library browsing, EN/Bilingual/ZH toggling,
  Mindmap expansion, click-to-seek, and cross-episode full-text search work
  out-of-the-box in <1 second without downloading any models.
- Generates clean, gentle harmonic chime WAV audio using Python stdlib
  `wave`, `math`, and `struct` so HTML5 `<audio>` play/pause/seek/Range
  streaming works authentically offline.
"""

from __future__ import annotations

import copy
from functools import lru_cache
import io
import math
import struct
from typing import Any, Dict, List, Tuple
import wave

DEMO_EPISODE_ID = "demo-apple-silicon-local-podwise"
DEMO_ZH_EPISODE_ID = "demo-mlx-edge-agents-zh"


def _make_cover_svg_data_uri(
    *,
    bg_start: str,
    bg_end: str,
    accent: str,
    badge: str,
    title_line1: str,
    title_line2: str,
) -> str:
    """Build a crisp self-contained SVG cover data URI (zero external requests)."""
    from html import escape as xml_escape
    from urllib.parse import quote

    badge_esc = xml_escape(badge)
    line1_esc = xml_escape(title_line1)
    line2_esc = xml_escape(title_line2)

    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400" width="400" height="400">'
        "<defs>"
        f'<linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
        f'<stop offset="0%" stop-color="{bg_start}"/>'
        f'<stop offset="100%" stop-color="{bg_end}"/>'
        "</linearGradient>"
        '<radialGradient id="glow" cx="75%" cy="22%" r="60%">'
        f'<stop offset="0%" stop-color="{accent}" stop-opacity="0.45"/>'
        f'<stop offset="100%" stop-color="{accent}" stop-opacity="0"/>'
        "</radialGradient>"
        "</defs>"
        '<rect width="400" height="400" rx="36" fill="url(#g)"/>'
        '<rect width="400" height="400" rx="36" fill="url(#glow)"/>'
        # Subtle acoustic waveform bars
        '<g opacity="0.92" fill="#FFFFFF">'
        '<rect x="52" y="136" width="12" height="48" rx="6" opacity="0.45"/>'
        '<rect x="76" y="114" width="12" height="92" rx="6" opacity="0.65"/>'
        '<rect x="100" y="88" width="12" height="144" rx="6" opacity="0.9"/>'
        '<rect x="124" y="106" width="12" height="108" rx="6" opacity="0.75"/>'
        '<rect x="148" y="76" width="12" height="168" rx="6"/>'
        '<rect x="172" y="118" width="12" height="84" rx="6" opacity="0.7"/>'
        '<rect x="196" y="96" width="12" height="128" rx="6" opacity="0.88"/>'
        '<rect x="220" y="128" width="12" height="64" rx="6" opacity="0.55"/>'
        "</g>"
        # Pill badge
        '<rect x="52" y="40" width="154" height="30" rx="15" fill="rgba(255,255,255,0.16)"/>'
        f'<text x="129" y="60" text-anchor="middle" fill="#FFFFFF" '
        'font-family="-apple-system,BlinkMacSystemFont,Inter,sans-serif" '
        'font-size="12.5" font-weight="600" letter-spacing="0.8">'
        f"{badge_esc}</text>"
        # Title lines
        f'<text x="52" y="302" fill="#FFFFFF" '
        'font-family="-apple-system,BlinkMacSystemFont,Inter,sans-serif" '
        'font-size="34" font-weight="700" letter-spacing="-0.8">'
        f"{line1_esc}</text>"
        f'<text x="52" y="346" fill="rgba(255,255,255,0.84)" '
        'font-family="-apple-system,BlinkMacSystemFont,Inter,sans-serif" '
        'font-size="28" font-weight="500" letter-spacing="-0.4">'
        f"{line2_esc}</text>"
        "</svg>"
    )
    return "data:image/svg+xml;utf8," + quote(svg)


DEMO_COVER_EN = _make_cover_svg_data_uri(
    bg_start="#3B1D8F",
    bg_end="#17112B",
    accent="#A78BFA",
    badge="SILICON & SIGNAL",
    title_line1="Apple Silicon",
    title_line2="Local AI Audio",
)

DEMO_COVER_ZH = _make_cover_svg_data_uri(
    bg_start="#0F4C5C",
    bg_end="#111827",
    accent="#38BDF8",
    badge="硬件与算法",
    title_line1="MLX 端侧推理",
    title_line2="本地播客工作流",
)


@lru_cache(maxsize=4)
def generate_demo_wav_bytes(variant: str = "primary", duration_seconds: float = 24.0) -> bytes:
    """Synthesize a clean, pleasant ambient chord/chime WAV clip using stdlib only.

    Uses 16-bit mono PCM at 16 kHz (~384 KB for 12s, ~768 KB for 24s) so HTML5
    `<audio>` play, pause, scrub, and HTTP Range `206 Partial Content` work smoothly.
    """
    sample_rate = 16000
    total_frames = int(sample_rate * duration_seconds)
    # Gentle warm major-9th arpeggio chords shifting every 4 seconds
    if variant == "secondary":
        chords = [
            (220.00, 277.18, 329.63, 415.30),  # A maj7
            (196.00, 246.94, 293.66, 369.99),  # G maj7
            (174.61, 220.00, 261.63, 329.63),  # F maj7
            (164.81, 207.65, 246.94, 329.63),  # E
            (220.00, 261.63, 329.63, 392.00),  # Am7
            (196.00, 246.94, 293.66, 392.00),  # G
        ]
    else:
        chords = [
            (261.63, 329.63, 392.00, 493.88),  # C maj7
            (220.00, 261.63, 329.63, 392.00),  # A min7
            (174.61, 220.00, 261.63, 329.63),  # F maj7
            (196.00, 246.94, 293.66, 392.00),  # G6
            (261.63, 329.63, 392.00, 587.33),  # C add9
            (220.00, 293.66, 329.63, 440.00),  # A sus4
        ]

    chord_len = 4.0
    two_pi = 2.0 * math.pi
    samples = bytearray(total_frames * 2)

    for i in range(total_frames):
        t = i / sample_rate
        chord_idx = int(t // chord_len) % len(chords)
        local_t = t % chord_len
        freqs = chords[chord_idx]

        # Smooth attack/decay envelope per chord phrase
        if local_t < 0.08:
            env = local_t / 0.08
        elif local_t > chord_len - 0.35:
            env = max(0.0, (chord_len - local_t) / 0.35)
        else:
            env = math.exp(-0.55 * (local_t - 0.08))

        # Subtle master fade-in/out
        if t < 0.05:
            env *= t / 0.05
        elif t > duration_seconds - 0.2:
            env *= max(0.0, (duration_seconds - t) / 0.2)

        # Blend chord harmonics + subtle rhythmic bell accent at start of each chord
        val = 0.0
        for idx, f in enumerate(freqs):
            weight = 0.34 if idx == 0 else (0.24 if idx < 3 else 0.16)
            val += weight * math.sin(two_pi * f * t)
        # Soft octave sparkle on chord change
        sparkle_env = math.exp(-4.5 * local_t)
        val += 0.12 * sparkle_env * math.sin(two_pi * (freqs[-1] * 2.0) * t)

        pcm = max(-32767, min(32767, int(val * env * 12500.0)))
        struct.pack_into("<h", samples, i * 2, pcm)

    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(bytes(samples))
    return buf.getvalue()


def _build_primary_demo() -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """Build flagship bilingual (`en_bilingual`) demo episode metadata + notes."""
    metadata: Dict[str, Any] = {
        "schema_version": "1.0",
        "source_platform": "apple_podcasts",
        "episode_id": DEMO_EPISODE_ID,
        "podcast_id": "silicon-and-signal",
        "canonical_url": "https://github.com/JinghaoZhao/podlocal",
        "podcast_url": "https://github.com/JinghaoZhao/podlocal",
        "podcast": {
            "title": "Silicon & Signal",
            "author": "Maya Lin",
            "brief": "Deep technical conversations on local AI systems, Apple Silicon, and open-source developer tools.",
            "description": "Weekly interviews with ML systems engineers building fast, private, local-first AI software.",
            "cover_url": DEMO_COVER_EN,
            "podcasters": [
                {"nickname": "Maya Lin", "bio": "Host & ML Systems Writer"},
            ],
        },
        "episode": {
            "title": "Inside Apple Silicon & Local AI Audio — Building a 75× Real-Time Podwise Alternative",
            "pub_date_utc": "2026-12-01T16:00:00Z",
            "pub_date_cst": "2026-12-02T00:00:00+08:00",
            "duration_seconds": 3357,
            "duration_formatted": "55:57",
            "cover_url": DEMO_COVER_EN,
            "labels": ["Apple Silicon", "MLX", "Local AI", "Audio", "Open Source"],
        },
        "language": {
            "primary": "en",
            "is_bilingual": True,
            "has_code_switching": False,
            "notes": "English technical podcast with paired Simplified Chinese Podwise translation.",
        },
        "speakers_from_shownotes": [
            {"role": "host", "name": "Maya Lin", "title": "Host, Silicon & Signal"},
            {"role": "guest", "name": "Alex Rivera", "title": "Staff ML Systems Engineer"},
        ],
        "chapters_from_shownotes": [
            {"start_seconds": 0, "timestamp": "00:00", "title": "Why Local-First Podcast Intelligence Beats Cloud Subscriptions"},
            {"start_seconds": 845, "timestamp": "14:05", "title": "Diarize-First Architecture: CoreML Senko + Zero HF_TOKEN"},
            {"start_seconds": 1760, "timestamp": "29:20", "title": "75× Real-Time ASR on Apple Silicon with MLX Qwen3-ASR"},
            {"start_seconds": 2580, "timestamp": "43:00", "title": "Bilingual Synthesis, Obsidian Vaults & Open-Source PKM"},
        ],
        "audio": {
            "url": f"/api/episodes/{DEMO_EPISODE_ID}/audio",
            "mime_type": "audio/wav",
            "format": "wav",
            "channels": 1,
            "sample_rate_hz": 16000,
            "measured_duration_seconds": 3357.0,
        },
        "fetched_at_utc": "2026-12-01T16:05:00Z",
    }

    notes: Dict[str, Any] = {
        "schema_version": "1.0",
        "episode_id": DEMO_EPISODE_ID,
        "is_bilingual": True,
        "speaker_map": {
            "Speaker 1": "Maya Lin",
            "Speaker 2": "Alex Rivera",
        },
        "summary": {
            "text": (
                "In this episode of Silicon & Signal, Maya Lin talks with ML systems engineer Alex Rivera about "
                "rebuilding the entire Podwise podcast-intelligence stack to run 100% locally on Apple Silicon at "
                "75× real-time speed. Instead of paying $15–$20/month in cloud transcription subscriptions or wrestling "
                "with gated HuggingFace Pyannote tokens, the architecture pairs CoreML-accelerated Senko diarization "
                "(Pyannote segmentation + CAM++ speaker embeddings on the Apple Neural Engine) with batched 8-bit "
                "MLX Qwen3-ASR-1.7B decoding—processing a full 56-minute episode in roughly 45 seconds.\n\n"
                "The conversation dives into why diarizing before transcribing eliminates cross-speaker boundary smear, "
                "how low-energy waveform splitting prevents mid-word truncation on long monologues, and why glossary-first "
                "bilingual EN→ZH synthesis produces far higher domain consistency across Obsidian, Notion, and interactive "
                "local web readers without locking users into any single cloud vendor."
            ),
            "translation": (
                "在本期《Silicon & Signal》中，Maya Lin 与机器学习系统工程师 Alex Rivera 深入探讨了如何在 Apple Silicon 上以 "
                "75 倍实时速度完全本地重构 Podwise 级播客知识引擎。与其每月支付 15–20 美元云端转写订阅费、或折腾需要审批的 "
                "HuggingFace Pyannote 令牌，这套架构将 CoreML 加速的 Senko 说话人分离（在 Apple 神经网络引擎上运行 Pyannote 分段 "
                "+ CAM++ 声纹嵌入）与批处理 8-bit MLX Qwen3-ASR-1.7B 相结合，仅需约 45 秒即可处理完一期 56 分钟的完整播客。\n\n"
                "两人进一步拆解了“先分离、后转写”为何能消除跨说话人边界串词，低能量波形切分如何避免长独白在词中被截断，以及“术语表先行”的"
                "英译中双语合成如何在 Obsidian、Notion 与本地交互式网页阅读器之间保持高度一致的专业表达，彻底摆脱单一云厂商绑定。"
            ),
        },
        "takeaways": [
            {
                "text": "Unified memory on Apple Silicon eliminates PCIe host-to-device copies, allowing a 56-minute podcast to finish full diarization + ASR in ~45 seconds (75× real-time).",
                "translation": "Apple Silicon 的统一内存消除了 PCIe 主机与设备间的数据拷贝，使 56 分钟播客在约 45 秒内即可完成完整说话人分离与语音识别（75 倍实时速度）。",
            },
            {
                "text": "Running speaker diarization before ASR ('diarize-first') keeps every audio slice single-speaker, preventing ASR decoders from blending overlapping voices and improving punctuation accuracy.",
                "translation": "采用“先说话人分离、后语音识别（Diarize-First）”流程，可确保每段音频切片仅含单一说话人，避免解码器混淆叠声并显著提升标点准确度。",
            },
            {
                "text": "CoreML-compiled Senko (Pyannote segmentation + CAM++ embeddings) runs directly on the Apple Neural Engine with zero HuggingFace tokens or gated model approvals.",
                "translation": "基于 CoreML 编译的 Senko（Pyannote 分段 + CAM++ 声纹）直接在 Apple 神经网络引擎上运行，无需任何 HuggingFace Token 或门控模型审批。",
            },
            {
                "text": "Splitting long speaker monologues at local RMS energy valleys (between 16s and 28s) avoids mid-word clipping while keeping MLX batch decoding saturated.",
                "translation": "在 16 至 28 秒区间内的局部 RMS 能量低谷处切分长独白，既能避免在词语中间截断，又能让 MLX 批处理解码保持满载吞吐。",
            },
            {
                "text": "8-bit quantized Qwen3-ASR-1.7B achieves near-FP16 word error rates on technical English and Mandarin code-switching while fitting comfortably inside 2 GB of unified RAM.",
                "translation": "8-bit 量化的 Qwen3-ASR-1.7B 在技术英语和中英夹杂场景下达到接近 FP16 的词错率，同时内存占用不到 2 GB 统一内存。",
            },
            {
                "text": "Establishing a canonical keyword glossary before translating turns ensures technical acronyms, company names, and domain terms stay 100% consistent across all 7 structured note sections.",
                "translation": "在翻译逐字稿前先锁定核心术语表，可确保技术缩写、公司名称与领域概念在全部 7 个结构化笔记模块中保持 100% 一致。",
            },
            {
                "text": "Supporting pluggable synthesis backends (local Ollama, Google Gemini, DeepSeek, OpenAI-compatible APIs, or Agent Skills) removes the biggest adoption barrier for self-hosted knowledge workers.",
                "translation": "支持可插拔的合成后端（本地 Ollama、Google Gemini、DeepSeek、OpenAI 兼容接口或 Agent Skill），消除了自托管知识工作者上手的最大门槛。",
            },
            {
                "text": "Treating `notes.json` as the single canonical source of truth lets users export the exact same structured knowledge to a Local Web Reader, Obsidian Vault, Notion, SRT/VTT subtitles, and standalone HTML.",
                "translation": "以 `notes.json` 作为唯一规范数据源，用户即可将同一份结构化知识一键分发至本地网页阅读器、Obsidian 知识库、Notion、SRT/VTT 字幕及离线 HTML。",
            },
        ],
        "qas": [
            {
                "question": "Why is 'diarize-first' fundamentally cleaner than transcribing first and aligning speaker timestamps afterward?",
                "question_zh": "为什么“先说话人分离、后转写”从根本上比“先转写再对齐说话人时间戳”更干净？",
                "answer": "When you run ASR on raw multi-speaker audio, the decoder frequently merges a host's quick interjection into the guest's sentence, forcing brittle word-level timestamp alignment afterward. By diarizing first and slicing audio strictly along speaker turns, every chunk sent to Qwen3-ASR belongs to one voice, yielding sharper turn boundaries and cleaner speaker attribution.",
                "answer_zh": "若直接对原始多人音频做 ASR，解码器常会把主持人的简短插话混进嘉宾句子里，导致事后词级时间戳对齐非常脆弱。先分离再按说话人轮次切片，送入 Qwen3-ASR 的每一段都只含一个声音，从而获得更清晰的轮次边界与准确的说话人归属。",
                "question_speaker": "Maya Lin",
                "answer_speaker": "Alex Rivera",
                "timestamp": "00:14:22",
            },
            {
                "question": "How does CoreML Senko eliminate the infamous HuggingFace token hurdle that trips up Pyannote users?",
                "question_zh": "CoreML 版 Senko 是如何彻底解决困扰 Pyannote 用户的 HuggingFace Token 门槛的？",
                "answer": "Standard Pyannote pipelines require users to create a HuggingFace account, accept two gated model licenses, and manage a read token in environment variables. Senko packages pre-converted CoreML weights for segmentation and CAM++ embeddings that download cleanly and run natively on the Apple Neural Engine—cutting setup from 15 minutes of auth errors to a single command.",
                "answer_zh": "传统 Pyannote 流程要求用户注册 HuggingFace、手动同意两份门控模型协议并配置环境变量 Token。Senko 将预转换好的 CoreML 分段与 CAM++ 声纹权重直接打包，开箱即用并在 Apple 神经网络引擎原生加速，把原本 15 分钟的鉴权排错压缩成一条命令。",
                "question_speaker": "Maya Lin",
                "answer_speaker": "Alex Rivera",
                "timestamp": "00:18:40",
            },
            {
                "question": "What actually enables 75× real-time throughput on a MacBook Pro without a discrete NVIDIA GPU?",
                "question_zh": "在没有独立 NVIDIA 显卡的 MacBook Pro 上，究竟是什么实现了 75 倍实时吞吐？",
                "answer": "Three compounding optimizations: first, Senko offloads diarization to the Neural Engine in ~8 seconds; second, MLX executes 8-bit quantized Qwen3-ASR directly on Apple Silicon GPU cores over unified memory with zero CPU-GPU copies; third, batching 8 speaker slices together amortizes matrix-weight bandwidth across turns so GPU utilization stays above 85%.",
                "answer_zh": "三大叠加优化共同发力：第一，Senko 把说话人分离卸载到神经网络引擎，仅耗时约 8 秒；第二，MLX 在统一内存上直接用 GPU 核心执行 8-bit 量化 Qwen3-ASR，零 CPU-GPU 拷贝；第三，每次将 8 段说话人切片打包批处理，摊薄矩阵权重带宽开销，使 GPU 利用率稳定保持在 85% 以上。",
                "question_speaker": "Maya Lin",
                "answer_speaker": "Alex Rivera",
                "timestamp": "00:31:15",
            },
            {
                "question": "How do you prevent long 2-minute guest monologues from getting truncated mid-word during chunking?",
                "question_zh": "如何防止嘉宾两分钟的长独白在分块时被从单词中间硬生生截断？",
                "answer": "Instead of blind fixed-interval slicing at 30 seconds, the planner scans the 16-to-28-second window for the lowest 200-millisecond RMS energy valley—which reliably lands inside a natural breath or clause pause. It then adds 150ms of symmetric padding around the slice and stitches consecutive turns from the same speaker cleanly.",
                "answer_zh": "规划器不会在 30 秒处做机械硬切，而是在 16 到 28 秒窗口内扫描 200 毫秒滑动窗口的最低 RMS 能量谷值——这里几乎总是自然换气或句间停顿。随后在切片两端各补 150 毫秒缓冲，并将同一说话人的连续分段自然拼接。",
                "question_speaker": "Maya Lin",
                "answer_speaker": "Alex Rivera",
                "timestamp": "00:36:08",
            },
            {
                "question": "Why does Podwise's signature purple-background bilingual layout work so well for technical learners?",
                "question_zh": "为什么 Podwise 标志性的紫底双语排版对技术学习者特别友好？",
                "answer": "When reading an English systems podcast, you want the original technical phrasing right in front of you so nuance isn't lost in translation, while a soft purple-tinted Chinese translation directly beneath lets your eyes verify dense arguments at 3× reading speed. Keeping a 1-to-1 turn pairing lets learners toggle between Bilingual, English-only, and Chinese-only effortlessly.",
                "answer_zh": "阅读英文技术播客时，保留原汁原味的专业表述能避免失真，而紧贴其下的柔和紫底中文译文则让眼睛能以三倍速度核对复杂论点。严格的一对一轮次对齐也让学习者能在“双语 / 纯英 / 纯中”三种视图间无缝切换。",
                "question_speaker": "Maya Lin",
                "answer_speaker": "Alex Rivera",
                "timestamp": "00:46:12",
            },
            {
                "question": "How do you keep a local web reader and exporter stack fast without dragging in Node.js, Webpack, or Electron?",
                "question_zh": "如何在不引入 Node.js、Webpack 或 Electron 的前提下，让本地网页阅读器与导出套件保持极致轻快？",
                "answer": "Python's standard library already ships `ThreadingHTTPServer`, HTTP Range streaming, `json`, and `urllib`. Pairing that with clean vanilla ES6 modules and CSS custom properties produces a sub-second startup, zero build step, zero dependency drift, and a tiny memory footprint—while still delivering keyboard shortcuts, instant cross-episode search, and live audio-synced highlighting.",
                "answer_zh": "Python 标准库本身就内置了 `ThreadingHTTPServer`、HTTP Range 流式传输、`json` 与 `urllib`。搭配干净的原生 ES6 模块和 CSS 变量，不仅能做到亚秒级启动、零构建步骤、零依赖膨胀，还能提供快捷键、跨节目即时全文检索与音频同步高亮。",
                "question_speaker": "Maya Lin",
                "answer_speaker": "Alex Rivera",
                "timestamp": "00:51:30",
            },
        ],
        "keywords": [
            {
                "term": "MLX",
                "term_zh": "Apple MLX 机器学习框架",
                "description": "Apple's array framework tailored for Apple Silicon unified memory; powers the 8-bit Qwen3-ASR inference stage.",
                "description_zh": "苹果专为 Apple Silicon 统一内存打造的数组与深度学习框架，驱动本流程的 8-bit Qwen3-ASR 推理阶段。",
                "category": "Framework",
            },
            {
                "term": "Senko",
                "term_zh": "Senko 说话人分离引擎",
                "description": "Zero-token CoreML diarization pipeline combining Pyannote segmentation and CAM++ embeddings on the Apple Neural Engine.",
                "description_zh": "免 Token 的 CoreML 说话人分离流水线，在 Apple 神经网络引擎上结合 Pyannote 分段与 CAM++ 声纹嵌入。",
                "category": "Diarization",
            },
            {
                "term": "Qwen3-ASR-1.7B-8bit",
                "term_zh": "Qwen3-ASR 1.7B 8位量化语音模型",
                "description": "Multilingual speech recognition model excelling at English, Mandarin, and technical code-switching in under 2 GB RAM.",
                "description_zh": "擅长英语、中文及技术词夹杂的多语种语音识别模型，8-bit 量化后内存占用低于 2 GB。",
                "category": "Model",
            },
            {
                "term": "Diarize-First",
                "term_zh": "先分离后转写架构",
                "description": "Architectural pattern that identifies speaker turns before running ASR so each decoded slice contains a single voice.",
                "description_zh": "在语音识别前先完成说话人轮次切分的架构模式，确保每个解码切片仅含单一说话人。",
                "category": "Architecture",
            },
            {
                "term": "Unified Memory",
                "term_zh": "统一内存架构",
                "description": "Apple Silicon memory pool shared across CPU, GPU, and Neural Engine, eliminating costly PCIe tensor transfers.",
                "description_zh": "Apple Silicon 上由 CPU、GPU 与神经网络引擎共享的内存池，彻底消除昂贵的 PCIe 张量拷贝开销。",
                "category": "Hardware",
            },
            {
                "term": "RMS Energy Valley",
                "term_zh": "RMS 能量低谷切分",
                "description": "Root-mean-square acoustic energy minimum used to split long monologues at natural pauses rather than mid-word.",
                "description_zh": "利用短时均方根能量最小值寻找自然气口停顿点，避免长独白在词语中间被截断。",
                "category": "Signal Processing",
            },
            {
                "term": "HTTP Range (206)",
                "term_zh": "HTTP 字节范围请求（206）",
                "description": "Protocol mechanism allowing the browser audio player to seek instantaneously into 80+ MB local podcast files.",
                "description_zh": "支持浏览器音频播放器对 80 MB 以上本地播客文件实现毫秒级跳转与分段流式加载的协议机制。",
                "category": "Web",
            },
            {
                "term": "PKM",
                "term_zh": "个人知识管理（PKM）",
                "description": "Personal Knowledge Management workflows across tools like Obsidian, Notion, and Readwise built on portable Markdown.",
                "description_zh": "基于可迁移 Markdown 格式连接 Obsidian、Notion 与 Readwise 等工具的个人知识管理工作流。",
                "category": "Workflow",
            },
        ],
        "highlights": [
            {
                "time": "00:04:18",
                "start": 258,
                "speaker": "Alex Rivera",
                "text": "The moment a 56-minute podcast finishes transcribing in 45 seconds on your laptop in airplane mode, cloud audio subscriptions instantly feel archaic.",
                "translation": "当你在飞行模式下看着笔记本用 45 秒转完一期 56 分钟播客的那一刻，云端音频订阅服务瞬间就显得过时了。",
            },
            {
                "time": "00:14:22",
                "start": 862,
                "speaker": "Alex Rivera",
                "text": "Diarizing before ASR is the single highest-leverage decision in the pipeline—clean speaker slices fix half of your downstream punctuation and attribution bugs for free.",
                "translation": "“先分离再转写”是整条流水线里杠杆率最高的架构决策——干净的说话人切片能免费解决下游一半的标点与归属问题。",
            },
            {
                "time": "00:31:15",
                "start": 1875,
                "speaker": "Maya Lin",
                "text": "People assume 75× real-time requires a $3,000 desktop GPU, yet a quiet Apple Silicon laptop hits it using less power than a light bulb.",
                "translation": "大家总以为 75 倍实时速度非得配三千美元的桌面显卡，但一台安静的 Apple Silicon 笔记本用不到一只灯泡的功耗就跑出来了。",
            },
            {
                "time": "00:46:12",
                "start": 2772,
                "speaker": "Alex Rivera",
                "text": "Good bilingual notes never force you to choose between fidelity and speed: English preserves technical precision, while the soft purple Chinese block unlocks effortless scanning.",
                "translation": "好的双语笔记从不让你在精准和速度之间二选一：英文守住技术细节的原貌，柔和紫底中文块则释放极速扫读体验。",
            },
            {
                "time": "00:52:05",
                "start": 3125,
                "speaker": "Maya Lin",
                "text": "Your podcast highlights should live as plain JSON and Markdown on your own disk—searchable forever, portable to Obsidian or Notion, and never trapped behind a SaaS paywall.",
                "translation": "你的播客精华应当以纯 JSON 和 Markdown 留在你自己的硬盘里——永久可检索、随时迁移到 Obsidian 或 Notion，永远不被锁在 SaaS 付费墙后。",
            },
        ],
        "mindmap": [
            {
                "title": "Part 1: Local-First Audio Architecture",
                "title_zh": "第一部分：本地优先音频架构",
                "chapters": [
                    {
                        "title": "Why Local Beats Cloud Subscriptions",
                        "title_zh": "为何本地优先胜过云端订阅",
                        "bullets": [
                            {
                                "text": "Eliminates $15–$20/mo recurring fees and audio upload latency",
                                "translation": "省去每月 15–20 美元订阅费与漫长的音频上传等待",
                            },
                            {
                                "text": "Works 100% offline with full data ownership on local disk",
                                "translation": "支持 100% 离线运行，数据完全归属本地硬盘",
                            },
                            {
                                "text": "Unified ingestion across Xiaoyuzhou, Apple Podcasts, Spotify, YouTube, and RSS",
                                "translation": "统一接入小宇宙、Apple Podcasts、Spotify、YouTube 与 RSS",
                            },
                        ],
                    },
                    {
                        "title": "Diarize-First with CoreML Senko",
                        "title_zh": "基于 CoreML Senko 的先分离架构",
                        "bullets": [
                            {
                                "text": "Pyannote segmentation + CAM++ speaker embeddings run on Neural Engine",
                                "translation": "Pyannote 分段与 CAM++ 声纹嵌入直接在神经网络引擎运行",
                            },
                            {
                                "text": "Zero HuggingFace token or gated license setup required",
                                "translation": "零 HuggingFace Token、零门控模型审批配置",
                            },
                            {
                                "text": "Single-speaker turns prevent cross-voice boundary smear in ASR",
                                "translation": "单说话人切片彻底避免 ASR 跨声道边界串词",
                            },
                        ],
                    },
                ],
            },
            {
                "title": "Part 2: 75× Real-Time MLX Inference Engine",
                "title_zh": "第二部分：75 倍实时 MLX 推理引擎",
                "chapters": [
                    {
                        "title": "Batched Qwen3-ASR-1.7B on Unified Memory",
                        "title_zh": "统一内存上的批处理 Qwen3-ASR-1.7B",
                        "bullets": [
                            {
                                "text": "8-bit quantization fits under 2 GB RAM with near-FP16 accuracy",
                                "translation": "8-bit 量化内存低于 2 GB，精度接近 FP16",
                            },
                            {
                                "text": "Batch size 8 keeps Apple Silicon GPU utilization above 85%",
                                "translation": "批大小 8 让 Apple Silicon GPU 利用率保持 85% 以上",
                            },
                            {
                                "text": "RMS energy-valley splitting cleanly segments 2-minute monologues",
                                "translation": "RMS 能量低谷切分平滑处理两分钟以上长独白",
                            },
                        ],
                    },
                ],
            },
            {
                "title": "Part 3: Bilingual Synthesis & Open PKM Ecosystem",
                "title_zh": "第三部分：双语合成与开放知识管理生态",
                "chapters": [
                    {
                        "title": "Pluggable LLMs & Glossary-First Translation",
                        "title_zh": "可插拔大模型与术语表先行翻译",
                        "bullets": [
                            {
                                "text": "Runs via local Ollama, Gemini, DeepSeek, OpenAI-compatible endpoints, or Agent Skills",
                                "translation": "兼容本地 Ollama、Gemini、DeepSeek、OpenAI 兼容接口及 Agent Skill",
                            },
                            {
                                "text": "Canonical glossary locks terminology across Summary, Q&A, Mindmap, and Transcript",
                                "translation": "统一术语表锁定摘要、问答、脑图与逐字稿全文译名",
                            },
                        ],
                    },
                    {
                        "title": "Export Anywhere & Interactive Local Web Reader",
                        "title_zh": "全平台导出与本地交互式网页阅读器",
                        "bullets": [
                            {
                                "text": "Zero-dependency Python Web UI with HTTP Range audio sync and dark mode",
                                "translation": "零依赖 Python 网页界面，支持 HTTP Range 音频同步与深色模式",
                            },
                            {
                                "text": "One-click exports to Obsidian Vault, Notion, SRT/VTT subtitles, and offline HTML",
                                "translation": "一键导出至 Obsidian 知识库、Notion、SRT/VTT 字幕与离线 HTML",
                            },
                        ],
                    },
                ],
            },
        ],
        "chapters": [
            {
                "title": "Why Local-First Podcast Intelligence Beats Cloud Subscriptions",
                "title_zh": "为何本地优先播客知识引擎胜过云端订阅",
                "time": "00:00:00",
                "start": 0,
                "summary": "Maya and Alex unpack why heavy podcast listeners hit friction with cloud SaaS tools—subscription creep, upload delays, and locked-in notes—and outline the 56-minute-in-45-seconds local benchmark.",
                "summary_zh": "Maya 与 Alex 剖析深度播客听众在云端 SaaS 工具中遇到的痛点——订阅费叠加、上传延迟与笔记锁定，并给出 45 秒转完 56 分钟播客的本地基准。",
                "turns": [
                    {
                        "speaker": "Maya Lin",
                        "time": "00:00:12",
                        "start": 12,
                        "end": 128,
                        "text": "Welcome back to Silicon & Signal. Today I'm joined by Alex Rivera, who spent the last few months rebuilding a full Podwise-style podcast reader that runs completely locally on an Apple Silicon Mac. Alex, what pushed you to leave cloud transcription tools behind?",
                        "translation": "欢迎回到《Silicon & Signal》。今天我们请到了 Alex Rivera，他在过去几个月里在 Apple Silicon Mac 上完全本地重构了一套 Podwise 风格的播客阅读器。Alex，是什么促使你彻底告别云端转写工具的？",
                    },
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:02:08",
                        "start": 128,
                        "end": 258,
                        "text": "I listen to ten hours of technical interviews a week—mixing English AI shows and Mandarin founder podcasts on Xiaoyuzhou. Cloud services either charged twenty bucks a month, mangled bilingual code-switching, or trapped my highlights inside a proprietary web app I couldn't grep from my terminal.",
                        "translation": "我每周要听十个小时的技术访谈，既有英文 AI 节目，也有小宇宙上的中文创始人播客。云端服务要么每月收二十美元，要么把中英夹杂转得一团糟，或者把我的高亮锁在专有网页里，连在终端里 grep 都做不到。",
                    },
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:04:18",
                        "start": 258,
                        "end": 410,
                        "text": "The moment a 56-minute podcast finishes transcribing in 45 seconds on your laptop in airplane mode, cloud audio subscriptions instantly feel archaic. Everything stays on disk as structured JSON, Markdown, and local audio.",
                        "translation": "当你在飞行模式下看着笔记本用 45 秒转完一期 56 分钟播客的那一刻，云端音频订阅服务瞬间就显得过时了。所有内容都以结构化 JSON、Markdown 和本地音频留在你的硬盘上。",
                    },
                    {
                        "speaker": "Maya Lin",
                        "time": "00:06:50",
                        "start": 410,
                        "end": 845,
                        "text": "And importantly, it's not limited to one platform. You built a pure stdlib ingestion layer that resolves Xiaoyuzhou share links, Apple Podcasts, Spotify via RSS lookup, YouTube, and local audio files into one canonical metadata schema.",
                        "translation": "而且很关键的一点是，它不局限于单一平台。你用纯标准库写了一套接入层，把小宇宙分享链接、Apple Podcasts、通过 RSS 匹配的 Spotify、YouTube 以及本地音频统一归一化到同一套元数据协议。",
                    },
                ],
            },
            {
                "title": "Diarize-First Architecture: CoreML Senko + Zero HF_TOKEN",
                "title_zh": "先分离后转写架构：CoreML Senko 与零 HF_TOKEN",
                "time": "00:14:05",
                "start": 845,
                "summary": "Alex explains why running Senko CoreML diarization before ASR fixes turn-boundary artifacts and removes the gated HuggingFace authentication barrier.",
                "summary_zh": "Alex 解释为何在 ASR 之前先跑 Senko CoreML 说话人分离能根治轮次边界错位，并彻底消除 HuggingFace 门控鉴权障碍。",
                "turns": [
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:14:22",
                        "start": 862,
                        "end": 1120,
                        "text": "Diarizing before ASR is the single highest-leverage decision in the pipeline—clean speaker slices fix half of your downstream punctuation and attribution bugs for free. Each slice going into Qwen3-ASR has only one voice.",
                        "translation": "“先分离再转写”是整条流水线里杠杆率最高的架构决策——干净的说话人切片能免费解决下游一半的标点与归属问题。送进 Qwen3-ASR 的每个片段都只有单一说话人的声音。",
                    },
                    {
                        "speaker": "Maya Lin",
                        "time": "00:18:40",
                        "start": 1120,
                        "end": 1340,
                        "text": "Most open-source diarization repos lose 80% of users at step two because Pyannote asks for a HuggingFace token and two manual license clicks. How did CoreML Senko sidestep that?",
                        "translation": "大多数开源说话人分离仓库在第二步就会劝退 80% 的用户，因为 Pyannote 要求配置 HuggingFace Token 还要手动点两份协议。CoreML Senko 是怎么绕开这个坑的？",
                    },
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:22:20",
                        "start": 1340,
                        "end": 1760,
                        "text": "Senko ships Pyannote segmentation and CAM++ speaker embeddings compiled straight to CoreML. They execute on the Apple Neural Engine in about 8 seconds for an hour-long show—no HF_TOKEN, no PyTorch CPU fallback, and it still keeps MLX Sortformer available as a switchable backend.",
                        "translation": "Senko 把 Pyannote 分段和 CAM++ 声纹嵌入直接编译成了 CoreML 模型。一小时的节目在 Apple 神经网络引擎上只需约 8 秒——无需 HF_TOKEN、不会回退到缓慢的 PyTorch CPU，同时还保留了 MLX Sortformer 作为可切换后端。",
                    },
                ],
            },
            {
                "title": "75× Real-Time ASR on Apple Silicon with MLX Qwen3-ASR",
                "title_zh": "基于 MLX Qwen3-ASR 的 Apple Silicon 75 倍实时识别",
                "time": "00:29:20",
                "start": 1760,
                "summary": "Deep dive into 8-bit MLX Qwen3-ASR-1.7B batching, unified memory bandwidth utilization, and RMS energy-valley splitting for long speaker turns.",
                "summary_zh": "深入拆解 8-bit MLX Qwen3-ASR-1.7B 批处理、统一内存带宽利用，以及针对长发言轮次的 RMS 能量低谷切分算法。",
                "turns": [
                    {
                        "speaker": "Maya Lin",
                        "time": "00:31:15",
                        "start": 1875,
                        "end": 2168,
                        "text": "People assume 75× real-time requires a $3,000 desktop GPU, yet a quiet Apple Silicon laptop hits it using less power than a light bulb. What's happening inside the MLX batching loop?",
                        "translation": "大家总以为 75 倍实时速度非得配三千美元的桌面显卡，但一台安静的 Apple Silicon 笔记本用不到一只灯泡的功耗就跑出来了。MLX 批处理循环内部究竟是怎么运作的？",
                    },
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:36:08",
                        "start": 2168,
                        "end": 2380,
                        "text": "Two things matter most: first, Qwen3-ASR-1.7B in 8-bit takes under 2 GB of unified RAM so weights stay hot across a batch of 8 speaker segments; second, whenever a guest talks for two minutes straight, we scan between 16 and 28 seconds for the lowest RMS energy valley so we cut cleanly on a breath pause instead of mid-syllable.",
                        "translation": "最核心的有两点：首先，8-bit 的 Qwen3-ASR-1.7B 仅占不到 2 GB 统一内存，权重可以在 8 段说话人批处理间保持常驻；其次，每当嘉宾连续讲两分钟时，我们会在 16 到 28 秒之间扫描最低 RMS 能量谷值，精准切在换气停顿处而不是音节中间。",
                    },
                    {
                        "speaker": "Maya Lin",
                        "time": "00:39:40",
                        "start": 2380,
                        "end": 2580,
                        "text": "And because we inject show-note hotwords and speaker hints from metadata.json, technical jargon like 'CoreML', 'Sortformer', or 'CapEx' comes out spelled right on the first pass.",
                        "translation": "而且因为我们把 metadata.json 里的 Shownotes 热词和说话人提示注入了识别阶段，像 CoreML、Sortformer 或 CapEx 这类专业术语第一遍就能拼对。",
                    },
                ],
            },
            {
                "title": "Bilingual Synthesis, Obsidian Vaults & Open-Source PKM",
                "title_zh": "双语合成、Obsidian 知识库与开放个人知识管理",
                "time": "00:43:00",
                "start": 2580,
                "summary": "How canonical `notes.json` unlocks glossary-consistent EN↔ZH purple_bg reading, zero-dependency local Web UI with HTTP Range playback, and 1-click Obsidian, Notion, SRT, and HTML exports.",
                "summary_zh": "规范化的 `notes.json` 如何打通术语一致的中英紫底双语阅读、支持 HTTP Range 播放的零依赖本地网页阅读器，以及 Obsidian、Notion、SRT 与 HTML 一键导出。",
                "turns": [
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:46:12",
                        "start": 2772,
                        "end": 2980,
                        "text": "Good bilingual notes never force you to choose between fidelity and speed: English preserves technical precision, while the soft purple Chinese block unlocks effortless scanning. And because synthesis natively supports local Ollama alongside Gemini, DeepSeek, Groq, and OpenAI-compatible APIs, you don't even need an AI IDE to run it.",
                        "translation": "好的双语笔记从不让你在精准和速度之间二选一：英文守住技术细节的原貌，柔和紫底中文块则释放极速扫读体验。而且现在合成阶段除了 Gemini、DeepSeek、Groq 和 OpenAI 兼容接口外还原生支持本地 Ollama，连 AI IDE 都不再是必需品。",
                    },
                    {
                        "speaker": "Alex Rivera",
                        "time": "00:49:40",
                        "start": 2980,
                        "end": 3125,
                        "text": "For the reader itself, we skipped Node and Electron completely. A pure stdlib Python `ThreadingHTTPServer` serves the web app, streams audio with `206 Partial Content` Range headers, and exports Obsidian YAML notes, Notion Markdown, SRT/VTT subtitles, and standalone HTML in one click.",
                        "translation": "至于阅读器本身，我们彻底跳过了 Node 和 Electron。一个纯标准库 Python `ThreadingHTTPServer` 就能托管整个网页应用、通过 `206 Partial Content` Range 请求流式播放音频，并一键导出 Obsidian YAML 笔记、Notion Markdown、SRT/VTT 字幕和离线 HTML。",
                    },
                    {
                        "speaker": "Maya Lin",
                        "time": "00:52:05",
                        "start": 3125,
                        "end": 3357,
                        "text": "Your podcast highlights should live as plain JSON and Markdown on your own disk—searchable forever, portable to Obsidian or Notion, and never trapped behind a SaaS paywall. Alex, thanks for walking us through the entire stack.",
                        "translation": "你的播客精华应当以纯 JSON 和 Markdown 留在你自己的硬盘里——永久可检索、随时迁移到 Obsidian 或 Notion，永远不被锁在 SaaS 付费墙后。Alex，感谢你带我们完整拆解这套架构。",
                    },
                ],
            },
        ],
    }

    return metadata, notes


def _build_secondary_zh_demo() -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """Build a crisp Mandarin single-language demo episode for multi-episode library & search."""
    metadata: Dict[str, Any] = {
        "schema_version": "1.0",
        "source_platform": "xiaoyuzhou",
        "episode_id": DEMO_ZH_EPISODE_ID,
        "podcast_id": "hardware-and-algo",
        "canonical_url": "https://github.com/JinghaoZhao/podlocal",
        "podcast_url": "https://github.com/JinghaoZhao/podlocal",
        "podcast": {
            "title": "硬件与算法",
            "author": "林舟",
            "brief": "聚焦端侧大模型、Apple Silicon 工程优化与开源个人知识工作流。",
            "cover_url": DEMO_COVER_ZH,
        },
        "episode": {
            "title": "EP.42 本地大模型推理实战：从 MLX 量化到 Obsidian 自动化知识库",
            "pub_date_utc": "2026-11-26T11:00:00Z",
            "pub_date_cst": "2026-11-26T19:00:00+08:00",
            "duration_seconds": 2538,
            "duration_formatted": "42:18",
            "cover_url": DEMO_COVER_ZH,
            "labels": ["MLX", "Ollama", "Obsidian", "端侧 AI"],
        },
        "language": {
            "primary": "zh-CN",
            "is_bilingual": False,
            "has_code_switching": True,
            "notes": "Mandarin Chinese with English technical terms (MLX, Ollama, Obsidian, YAML).",
        },
        "speakers_from_shownotes": [
            {"role": "host", "name": "林舟", "title": "主播"},
            {"role": "guest", "name": "陈默", "title": "端侧推理工程师"},
        ],
        "chapters_from_shownotes": [
            {"start_seconds": 0, "timestamp": "00:00", "title": "为什么 2026 年是端侧音频 AI 的拐点"},
            {"start_seconds": 1240, "timestamp": "20:40", "title": "用 Ollama + Obsidian 打造永久离线知识库"},
        ],
        "audio": {
            "url": f"/api/episodes/{DEMO_ZH_EPISODE_ID}/audio",
            "mime_type": "audio/wav",
            "format": "wav",
            "channels": 1,
            "sample_rate_hz": 16000,
            "measured_duration_seconds": 2538.0,
        },
        "fetched_at_utc": "2026-11-26T11:10:00Z",
    }

    notes: Dict[str, Any] = {
        "schema_version": "1.0",
        "episode_id": DEMO_ZH_EPISODE_ID,
        "is_bilingual": False,
        "speaker_map": {"Speaker 1": "林舟", "Speaker 2": "陈默"},
        "summary": {
            "text": (
                "本期《硬件与算法》围绕端侧语音识别与本地大模型推理展开实战复盘。林舟与陈默拆解了为什么 8-bit 量化后的小参数语音模型"
                "在统一内存架构上已经能跑出媲美云端 API 的准确率，并分享了一套零订阅费的“本地转写 → Ollama 结构化 → Obsidian 双链归档”个人知识闭环。"
            ),
            "translation": None,
        },
        "takeaways": [
            {"text": "在日常访谈与技术播客场景中，本地 1.7B–8B 量化模型已越过可用阈值，隐私与响应速度成为最大护城河。", "translation": None},
            {"text": "Obsidian YAML Frontmatter 与双向链接让播客知识点能直接融入个人长期研究网络，而不再沉睡在播放器收藏夹里。", "translation": None},
            {"text": "全链路纯标准库工具链极大降低了维护成本，让个人知识流水线可以稳定运行数年而无需反复修依赖。", "translation": None},
        ],
        "qas": [
            {
                "question": "本地跑 Ollama 总结一小时播客需要多大内存的 Mac？",
                "question_zh": None,
                "answer": "使用 Qwen3-8B 或 Llama-3.2 4-bit 量化模型时，16 GB 统一内存的 MacBook 就能流畅完成分段总结与结构化抽取；32 GB 及以上内存则可开启更长上下文窗口一次吞下整期逐字稿。",
                "answer_zh": None,
                "timestamp": "00:21:15",
            }
        ],
        "keywords": [
            {"term": "Ollama", "description": "轻量级本地大模型运行引擎，提供兼容 OpenAI 的本地 HTTP 接口。", "term_zh": None, "description_zh": None},
            {"term": "Obsidian", "description": "基于本地 Markdown 文件夹的双向链接知识库软件，支持 YAML 属性与 Callout 语法。", "term_zh": None, "description_zh": None},
        ],
        "highlights": [
            {
                "time": "00:08:30",
                "start": 510,
                "speaker": "陈默",
                "text": "只有当每期播客的笔记变成你本地文件夹里的 Markdown，知识才真正开始产生复利。",
                "translation": None,
            }
        ],
        "mindmap": [
            {
                "title": "端侧推理与本地知识闭环",
                "title_zh": None,
                "chapters": [
                    {
                        "title": "端侧音频 AI 拐点",
                        "title_zh": None,
                        "bullets": [
                            {"text": "统一内存带宽释放高吞吐量化推理", "translation": None},
                            {"text": "中英夹杂技术词识别准确度大幅提升", "translation": None},
                        ],
                    },
                    {
                        "title": "Ollama + Obsidian 工作流",
                        "title_zh": None,
                        "bullets": [
                            {"text": "一键导出带 YAML 与 Callout 的 Obsidian 笔记", "translation": None},
                            {"text": "跨节目全文检索直达原始音频时间戳", "translation": None},
                        ],
                    },
                ],
            }
        ],
        "chapters": [
            {
                "title": "为什么 2026 年是端侧音频 AI 的拐点",
                "title_zh": None,
                "time": "00:00:00",
                "start": 0,
                "summary": "回顾语音模型量化与 Apple Silicon 统一内存如何让端侧转写速度突破几十倍实时。",
                "summary_zh": None,
                "turns": [
                    {
                        "speaker": "林舟",
                        "time": "00:00:15",
                        "start": 15,
                        "end": 280,
                        "text": "欢迎来到《硬件与算法》第 42 期。今天我们聊聊怎么把每天听的播客真正沉淀成可检索的本地知识资产。",
                        "translation": None,
                    },
                    {
                        "speaker": "陈默",
                        "time": "00:08:30",
                        "start": 510,
                        "end": 1240,
                        "text": "只有当每期播客的笔记变成你本地文件夹里的 Markdown，知识才真正开始产生复利。MLX 让我们在笔记本上几十分钟音频几十秒就能转完。",
                        "translation": None,
                    },
                ],
            },
            {
                "title": "用 Ollama + Obsidian 打造永久离线知识库",
                "title_zh": None,
                "time": "00:20:40",
                "start": 1240,
                "summary": "演示如何把本地结构化笔记无缝同步到 Obsidian Vault，并用全文检索串联多期观点。",
                "summary_zh": None,
                "turns": [
                    {
                        "speaker": "陈默",
                        "time": "00:21:15",
                        "start": 1275,
                        "end": 2538,
                        "text": "在 16 GB 内存的 MacBook 上用 Ollama 跑 8B 量化模型做结构化提炼，再导出成带 YAML 属性和时间戳高亮的 Obsidian 文档，整套流程完全免费且离线可控。",
                        "translation": None,
                    }
                ],
            },
        ],
    }

    return metadata, notes


def get_demo_episodes() -> Dict[str, Tuple[Dict[str, Any], Dict[str, Any]]]:
    """Return deep copies of all built-in demo episodes keyed by episode_id."""
    primary_meta, primary_notes = _build_primary_demo()
    zh_meta, zh_notes = _build_secondary_zh_demo()
    return {
        DEMO_EPISODE_ID: (copy.deepcopy(primary_meta), copy.deepcopy(primary_notes)),
        DEMO_ZH_EPISODE_ID: (copy.deepcopy(zh_meta), copy.deepcopy(zh_notes)),
    }


def get_demo_audio_bytes(episode_id: str) -> bytes:
    """Return synthesized WAV audio bytes for a demo episode."""
    if episode_id == DEMO_ZH_EPISODE_ID:
        return generate_demo_wav_bytes("secondary", duration_seconds=20.0)
    return generate_demo_wav_bytes("primary", duration_seconds=24.0)
