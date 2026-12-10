import { AcousticCoreScene } from './scene.js';

/* ==========================================================================
   1. Boot Three.js Acoustic Knowledge Core
   ========================================================================== */
let scene = null;
const canvas = document.getElementById('acoustic-canvas');

function initThreeScene() {
  if (!canvas) return;
  try {
    scene = new AcousticCoreScene(canvas);
  } catch (err) {
    console.warn('[PodLocal 3D] WebGL fallback active:', err);
  }
}

initThreeScene();

// Subtle acoustic pulse when clicking non-interactive space
document.addEventListener('pointerdown', (e) => {
  if (!scene) return;
  const tag = e.target.closest('a, button, input, summary, pre, code');
  if (!tag) scene.triggerPulse(0.85);
});

/* ==========================================================================
   2. 3D Core Mode Switcher & Real-Time Web Audio FFT Toggle
   ========================================================================== */
const modeBtns = document.querySelectorAll('[data-3d-mode]');
modeBtns.forEach((btn) => {
  btn.addEventListener('click', () => {
    const mode = btn.getAttribute('data-3d-mode');
    const isAlreadyActive = btn.classList.contains('is-active') && scene && scene.modeOverride === mode;
    modeBtns.forEach((b) => b.classList.remove('is-active'));
    if (isAlreadyActive) {
      if (scene) scene.setModeOverride(null);
      return;
    }
    btn.classList.add('is-active');
    if (scene) scene.setModeOverride(mode === 'auto' ? null : mode);
  });
});

// Resume scroll-choreographed 3D morphing seamlessly once the visitor scrolls into the story
window.addEventListener('scroll', () => {
  if (scene && scene.modeOverride && window.scrollY > window.innerHeight * 0.55) {
    scene.modeOverride = null;
  }
}, { passive: true });

const audioButtons = document.querySelectorAll('[data-audio-toggle]');
audioButtons.forEach((btn) => {
  btn.addEventListener('click', async () => {
    if (!scene) return;
    const active = await scene.toggleAudio();
    audioButtons.forEach((b) => {
      b.classList.toggle('is-active', active);
      b.setAttribute('aria-pressed', String(active));
      const labelEl = b.querySelector('[data-audio-label]');
      if (labelEl) {
        const isZh = document.documentElement.lang === 'zh-CN';
        labelEl.textContent = active
          ? (isZh ? '声波响应中' : 'Audio Live')
          : (isZh ? '开启 3D 声波' : 'Audio Core');
      }
    });
  });
});

/* ==========================================================================
   3. Interactive Studio Workbench Tabs
   ========================================================================== */
function bindTabGroup(tabSelector, paneSelector, attrName) {
  const tabs = document.querySelectorAll(tabSelector);
  const panes = document.querySelectorAll(paneSelector);
  tabs.forEach((tab) => {
    tab.addEventListener('click', () => {
      const target = tab.getAttribute(attrName);
      tabs.forEach((t) => {
        const active = t === tab;
        t.classList.toggle('is-active', active);
        t.setAttribute('aria-selected', String(active));
      });
      panes.forEach((p) => {
        p.classList.toggle('is-active', p.getAttribute(attrName) === target);
      });
      if (scene) scene.triggerPulse(0.45);
    });
  });
}

bindTabGroup('[data-studio-tab]', '[data-studio-pane]', 'data-studio-tab');
bindTabGroup('[data-install-tab]', '[data-install-pane]', 'data-install-tab');

/* ==========================================================================
   4. Live 9-Language Bilingual Translation Preview
   ========================================================================== */
const BILINGUAL_DATA = {
  zh: {
    label: '中文 · Bilingual',
    q1: '在 Apple Silicon 上结合 CoreML 说话人分离（6.13秒）与 Qwen3-ASR MLX 语音识别（35.91秒），56 分钟长播客仅需约 42 秒即可完成本地转写——全程零云端上传、零 HF_TOKEN。',
    q2: '知识库不该被锁在每月 20 美元的 SaaS 订阅里。PodLocal 直接输出 Obsidian、Notion MCP、Logseq、Anki 记忆卡和 Tana Paste，永久留在你自己的硬盘。',
  },
  ja: {
    label: '日本語 · Bilingual',
    q1: 'Apple Silicon 上で CoreML 話者分離（6.13秒）と Qwen3-ASR MLX（35.91秒）を組み合わせることで、56分のポッドキャストを約42秒で完全ローカル文字起こしできます。',
    q2: '知識ベースを月額20ドルのクラウドに閉じ込める必要はありません。Obsidian、Notion MCP、Logseq、Anki、Tana へ直接エクスポートできます。',
  },
  ko: {
    label: '한국어 · Bilingual',
    q1: 'Apple Silicon에서 CoreML 화자 분리(6.13초)와 Qwen3-ASR MLX(35.91초)를 결합하면 56분 분량의 팟캐스트를 클라우드 키 없이 약 42초 만에 로컬에서 전사할 수 있습니다.',
    q2: '지식 베이스가 월 20달러 SaaS에 갇혀서는 안 됩니다. Obsidian, Notion MCP, Logseq, Anki, Tana로 바로 내보낼 수 있습니다.',
  },
  es: {
    label: 'Español · Bilingual',
    q1: 'Al combinar diarización CoreML (6.13s) con Qwen3-ASR MLX (35.91s) en Apple Silicon, un episodio de 56 minutos se transcribe localmente en ~42 segundos sin claves en la nube.',
    q2: 'Tu base de conocimiento nunca debería quedar atrapada en un SaaS de $20/mes. Exporta directamente a Obsidian, Notion MCP, Logseq, Anki y Tana.',
  },
  fr: {
    label: 'Français · Bilingual',
    q1: 'En combinant la diarisation CoreML (6,13 s) et Qwen3-ASR MLX (35,91 s) sur Apple Silicon, un podcast de 56 minutes est transcrit localement en ~42 secondes sans clé cloud.',
    q2: 'Votre base de connaissances ne devrait jamais dépendre d’un abonnement à 20 $/mois. Exportez vers Obsidian, Notion MCP, Logseq, Anki et Tana.',
  },
  de: {
    label: 'Deutsch · Bilingual',
    q1: 'Durch CoreML-Sprecherdiarisierung (6,13 s) und Qwen3-ASR MLX (35,91 s) auf Apple Silicon wird ein 56-Minuten-Podcast in ~42 Sekunden komplett lokal transkribiert.',
    q2: 'Dein Wissensarchiv gehört auf deine Festplatte — nicht in ein 20-$/Monat-Abo. Direkter Export nach Obsidian, Notion MCP, Logseq, Anki und Tana.',
  },
  pt: {
    label: 'Português · Bilingual',
    q1: 'Combinando diarização CoreML (6,13s) e Qwen3-ASR MLX (35,91s) no Apple Silicon, um episódio de 56 minutos é transcrito localmente em ~42 segundos sem chaves na nuvem.',
    q2: 'Sua base de conhecimento não deve ficar presa em um SaaS de US$ 20/mês. Exporte direto para Obsidian, Notion MCP, Logseq, Anki e Tana.',
  },
  none: {
    label: 'Monolingual (Clean EN)',
    q1: '',
    q2: '',
  },
};

const langChips = document.querySelectorAll('[data-target-lang]');
const trans1El = document.getElementById('live-trans-1');
const trans2El = document.getElementById('live-trans-2');
const transBadge = document.getElementById('live-trans-badge');

langChips.forEach((chip) => {
  chip.addEventListener('click', () => {
    const code = chip.getAttribute('data-target-lang');
    const data = BILINGUAL_DATA[code];
    if (!data) return;
    langChips.forEach((c) => c.classList.toggle('is-active', c === chip));
    if (transBadge) transBadge.textContent = data.label;
    if (trans1El) {
      trans1El.textContent = data.q1;
      trans1El.style.display = data.q1 ? 'block' : 'none';
    }
    if (trans2El) {
      trans2El.textContent = data.q2;
      trans2El.style.display = data.q2 ? 'block' : 'none';
    }
    if (scene) scene.triggerPulse(0.4);
  });
});

// Timestamp pills trigger acoustic pulse + toast feedback
document.querySelectorAll('.ts-pill').forEach((pill) => {
  pill.addEventListener('click', () => {
    if (scene) scene.triggerPulse(0.65);
    const orig = pill.textContent;
    if (!orig.startsWith('▶')) {
      pill.textContent = `▶ ${orig}`;
      setTimeout(() => {
        pill.textContent = orig;
      }, 1400);
    }
  });
});

/* ==========================================================================
   5. Ask Episode (⌘J) Interactive Cited RAG Sandbox
   ========================================================================== */
const ASK_QA = {
  speed: {
    badge: '✦ Grounded in 3 transcript spans · Local RAG',
    answer:
      'On Apple Silicon (M-series), PodLocal processes a 55:57 episode in <strong>42.04 seconds total (~75× real-time)</strong>: Senko CoreML runs Pyannote VAD + CAM++ speaker diarization on the Apple Neural Engine in <strong>6.13s (~548× RT)</strong> with zero <code>HF_TOKEN</code>, followed by <code>mlx-community/Qwen3-ASR-1.7B-8bit</code> transcription in <strong>35.91s (~93× RT)</strong> across 234 speaker turns.',
    citations: ['[08:14] CoreML ANE Diarization', '[14:32] Qwen3-ASR-1.7B MLX', '[19:05] Linux faster-whisper Fallback'],
  },
  privacy: {
    badge: '✦ Grounded in 2 architecture spans · Zero Cloud ASR',
    answer:
      'PodLocal is <strong>100% local-first with zero telemetry</strong>. Audio never leaves your machine for transcription, API keys are stored strictly with <code>chmod 0600</code> in <code>~/.podlocal/config.json</code> (or <strong>iOS Keychain</strong> on iPhone), and pairing with <strong>Ollama</strong> (<code>qwen3:8b</code> / <code>gemma4:12b</code>) or <strong>LM Studio</strong> achieves 100% air-gapped offline synthesis.',
    citations: ['[24:18] Local Keychain & 0600 Vault', '[31:40] Air-Gapped Ollama Sidecar'],
  },
  pkm: {
    badge: '✦ Grounded in 3 export spans · 11 Open Formats',
    answer:
      'Every episode exports to <strong>11 open formats</strong> in one click or CLI flag (<code>--export all-pkm</code>): Obsidian YAML + callouts + <code>[[wiki-links]]</code>, exact Podwise-grade Notion MCP/REST Markdown, Readwise Highlights API/CSV with <code>time_offset</code>, Logseq outliner, Anki 2.1.54+ `.tsv` flashcards, Tana Paste `#podcast` supertags, SRT/VTT bilingual subtitles, Standalone HTML, and structured JSON.',
    citations: ['[38:11] Zero Lock-In Plain-Text PKM', '[44:27] Anki & Readwise Time Offsets'],
  },
};

const askBtns = document.querySelectorAll('[data-ask-key]');
const askBadge = document.getElementById('ask-demo-badge');
const askBody = document.getElementById('ask-demo-body');
const askCites = document.getElementById('ask-demo-cites');

askBtns.forEach((btn) => {
  btn.addEventListener('click', () => {
    const key = btn.getAttribute('data-ask-key');
    const item = ASK_QA[key];
    if (!item) return;
    askBtns.forEach((b) => b.classList.toggle('is-active', b === btn));
    if (askBadge) askBadge.textContent = item.badge;
    if (askBody) askBody.innerHTML = item.answer;
    if (askCites) {
      askCites.innerHTML = item.citations
        .map((c) => `<button type="button" class="ts-pill">${c}</button>`)
        .join('');
      askCites.querySelectorAll('.ts-pill').forEach((p) => {
        p.addEventListener('click', () => {
          if (scene) scene.triggerPulse(0.7);
        });
      });
    }
    if (scene) scene.triggerPulse(0.55);
  });
});

/* ==========================================================================
   6. Export Code Preview Switcher
   ========================================================================== */
const EXPORT_SAMPLES = {
  obsidian: `---
title: "Inside Apple Silicon & Local AI Audio"
podcast: "Local-First Engineering"
speakers: [Host, ML Systems Architect]
target_language: zh
tags: [podcast, apple-silicon, mlx, local-ai]
---

> [!summary] Executive Takeaway
> Senko CoreML (6.13s) + Qwen3-ASR MLX (35.91s) achieves ~75× real-time local transcription on Apple Silicon with zero cloud ASR keys.

- [08:14] **[[Apple Neural Engine]]** — Pyannote VAD + CAM++ runs completely locally without gated HF_TOKEN.
- [14:32] **[[Qwen3-ASR-1.7B-8bit]]** — Native EN/ZH/JA/KO mid-sentence code-switching.`,
  notion: `<callout icon="🎙️" color="purple_bg">
**PodLocal Structured Note** · 55:57 · 75× RT Local MLX · 9-Language Bilingual
</callout>

### Key Insights
- **Zero-Key Speaker Diarization** \`[08:14]\` — Senko CoreML runs on Apple Neural Engine (~548× RT).
- **14 AI Platforms** \`[24:18]\` — Switch seamlessly between Free Ollama, Gemini, Groq, Claude & DeepSeek.

<toggle>
  Full Synced Bilingual Transcript (234 turns)
</toggle>`,
  anki: `#separator:tab
#html:true
#deck:PodLocal::Local-First Engineering
#tags column:3
What makes Senko CoreML ideal for local podcast diarization?	Runs Pyannote VAD + CAM++ on Apple Neural Engine in 6.13s (~548× RT) with zero HF_TOKEN.	podlocal apple-silicon
How do you run PodLocal zero-clone in one command?	uvx --python 3.12 --from git+https://github.com/JinghaoZhao/podlocal.git podlocal ui --demo	podlocal cli`,
  tana: `%%tana%%
- Inside Apple Silicon & Local AI Audio #podcast
  - Show:: Local-First Engineering
  - Speed:: 75× Real-Time (42.04s / 55:57)
  - Highlights::
    - [08:14] Senko CoreML eliminates gated HF_TOKEN for local speaker diarization
    - [38:11] Export once to Obsidian, Notion, Readwise, Logseq, Anki & Tana`,
  readwise: `Highlight,Title,Author,URL,Note,Location,Location Type
"Senko CoreML + Qwen3-ASR MLX processes a 56-min episode in ~42s with zero cloud keys.","Inside Apple Silicon & Local AI Audio","Local-First Engineering","https://podlocal.madvincent.app/demo/","Key benchmark [08:14]",494,time_offset`,
};

const expBtns = document.querySelectorAll('[data-export-fmt]');
const expCode = document.getElementById('export-code-view');

expBtns.forEach((btn) => {
  btn.addEventListener('click', () => {
    const fmt = btn.getAttribute('data-export-fmt');
    if (!EXPORT_SAMPLES[fmt]) return;
    expBtns.forEach((b) => b.classList.toggle('is-active', b === btn));
    if (expCode) expCode.textContent = EXPORT_SAMPLES[fmt];
    if (scene) scene.triggerPulse(0.35);
  });
});

/* ==========================================================================
   7. One-Click Copy Buttons
   ========================================================================== */
document.querySelectorAll('[data-copy-target]').forEach((btn) => {
  btn.addEventListener('click', async () => {
    const id = btn.getAttribute('data-copy-target');
    const el = document.getElementById(id);
    if (!el) return;
    try {
      await navigator.clipboard.writeText(el.textContent.trim());
      const prev = btn.textContent;
      btn.textContent = 'Copied ✓';
      btn.classList.add('is-copied');
      if (scene) scene.triggerPulse(0.5);
      setTimeout(() => {
        btn.textContent = prev;
        btn.classList.remove('is-copied');
      }, 1800);
    } catch (_) {}
  });
});

/* ==========================================================================
   8. Scroll Reveal IntersectionObserver
   ========================================================================== */
const reveals = document.querySelectorAll('.reveal');
if ('IntersectionObserver' in window) {
  const io = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          io.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.12, rootMargin: '0px 0px -40px 0px' }
  );
  reveals.forEach((el) => io.observe(el));
} else {
  reveals.forEach((el) => el.classList.add('is-visible'));
}

/* ==========================================================================
   9. Instant Bilingual UI Toggle (EN <-> 中文)
   ========================================================================== */
const I18N = {
  zh: {
    nav_engine: '75× 引擎',
    nav_studio: '交互工作室',
    nav_eco: '生态矩阵',
    nav_compare: '横向对比',
    nav_install: '下载运行',
    nav_faq: '常见问题',
    nav_demo: '打开完整 Demo →',
    eyebrow: '开源 · MIT 协议 · APPLE SILICON 75× 实时 · iOS v1.4',
    hero_h1_1: '把每一期播客，炼成你的',
    hero_h1_2: '本地 AI 知识宇宙。',
    hero_lead:
      '<strong>PodLocal</strong> 是开源、本地优先的 AI 播客客户端与知识库（Podwise & Snipd 零订阅平替）。在 Apple Silicon 上 <strong>42 秒转写 56 分钟长播客（约 75× 实时）</strong>，零云端 ASR 密钥、零 HF_TOKEN；内置 <strong>14 大 AI 平台</strong>、<strong>9 语种双语精读</strong>、带时间戳跳转的 <strong>Ask AI 问答</strong>，以及 <strong>11 种 PKM / 学习格式导出</strong>。',
    cta_demo: '进入完整交互 Demo',
    cta_audio: '开启 3D 声波',
    cta_github: 'GitHub 源码',
    hud_title: '3D 声学知识内核',
    hud_hint: '点击背景触发声波脉冲 · 随滚动自动演进形态',
    m1_l: '56 分钟播客本地转写（Apple Silicon ~75× 实时）',
    m2_l: '永久开源 MIT（告别 $15–$20/月 订阅）',
    m3_l: '14 大 AI 平台（免费 Ollama / Gemini / Groq / DeepSeek）',
    m4_l: '11 种无锁导出（Obsidian · Notion · Readwise · Anki）',
    eng_kicker: '01 · APPLE SILICON 与跨平台引擎',
    eng_title: '56 分钟音频，42 秒本地出稿。音轨永不离开你的设备。',
    eng_desc:
      '无需上传云端排队、无需 OpenAI 语音账单、无需受限 Hugging Face Token。PodLocal 在 macOS 自动启用 Apple Neural Engine + MLX 加速，在 Linux / Windows / Docker 自动无缝切换 faster-whisper。',
    stu_kicker: '02 · 交互式 AI 播客工作室',
    stu_title: '双语精读、时间戳 RAG 问答、多端实拍与无锁导出。',
    stu_desc:
      '直接在下方切换 9 语种双语翻译、体验带 [MM:SS] 精准引用的 Ask AI、浏览 Web 与原生 SwiftUI iOS v1.4 实景，或一键进入完整 2 期音频交互 Demo。',
    eco_kicker: '03 · 全栈开放生态',
    eco_title: '14 个 AI 平台 × 15+ 播客源 × 11 种知识库导出。',
    eco_desc:
      '支持完全离线免费（Ollama / LM Studio）、大方免费额度（Gemini / Groq / OpenRouter / 硅基流动），以及前沿大模型（Claude / GPT / DeepSeek / Grok），一键接入 Apple Podcasts、Spotify、小宇宙、YouTube 与本地音频。',
    cmp_kicker: '04 · 客观横向对比',
    cmp_title: 'PodLocal vs. Podwise、Snipd 与自建脚本',
    cmp_desc: '零月费、零云端上传、零厂商锁定，核心能力全面开放源代码。',
    ins_kicker: '05 · 全平台开箱即用',
    ins_title: '双击 macOS 应用、一行 uvx、Docker，或原生 iOS 客户端。',
    ins_desc: '选择你最顺手的运行方式——30 秒内拥有属于自己的本地 AI 播客工作室。',
    faq_kicker: '06 · 常见问题（FAQ）',
    faq_title: '关于 PodLocal、本地隐私与 AI 模型的直白回答。',
    final_h2: '把播客里的真知灼见，真正留在自己手里。',
    final_p: '零安装在线体验完整双语阅读器、思维导图、Ask AI 与 14 平台设置面板，或 30 秒部署到本地。',
  },
};

const EN_DEFAULTS = {};
document.querySelectorAll('[data-i18n]').forEach((el) => {
  EN_DEFAULTS[el.getAttribute('data-i18n')] = el.innerHTML;
});

const langToggleBtn = document.getElementById('site-lang-toggle');
if (langToggleBtn) {
  langToggleBtn.addEventListener('click', () => {
    const nextIsZh = document.documentElement.lang !== 'zh-CN';
    document.documentElement.lang = nextIsZh ? 'zh-CN' : 'en';
    langToggleBtn.textContent = nextIsZh ? 'EN' : '中文';
    document.querySelectorAll('[data-i18n]').forEach((el) => {
      const key = el.getAttribute('data-i18n');
      if (nextIsZh && I18N.zh[key]) {
        el.innerHTML = I18N.zh[key];
      } else if (EN_DEFAULTS[key]) {
        el.innerHTML = EN_DEFAULTS[key];
      }
    });
    if (scene) scene.triggerPulse(0.5);
  });
}
