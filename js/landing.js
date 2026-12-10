import { AcousticCoreScene } from './scene.js';

/* ==========================================================================
   1. Boot Three.js Acoustic Knowledge Core
   ========================================================================== */
let scene = null;
const canvas = document.getElementById('acoustic-canvas');

try {
  if (canvas) scene = new AcousticCoreScene(canvas);
} catch (err) {
  console.warn('[PodLocal 3D] WebGL fallback active:', err);
}

// Gentle soundwave ripple on non-interactive canvas taps
document.addEventListener('pointerdown', (e) => {
  if (!scene) return;
  if (!e.target.closest('a, button, input, summary, pre, code')) {
    scene.triggerPulse(0.85);
  }
});

/* ==========================================================================
   2. 3D Story Mode Switcher & Ambient Audio Toggle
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

window.addEventListener(
  'scroll',
  () => {
    if (scene && scene.modeOverride && window.scrollY > window.innerHeight * 0.55) {
      scene.modeOverride = null;
    }
  },
  { passive: true }
);

const audioButtons = document.querySelectorAll('[data-audio-toggle]');
audioButtons.forEach((btn) => {
  btn.addEventListener('click', async () => {
    if (!scene) return;
    const active = await scene.toggleAudio();
    const isZh = document.documentElement.lang === 'zh-CN';
    audioButtons.forEach((b) => {
      b.classList.toggle('is-active', active);
      b.setAttribute('aria-pressed', String(active));
      const labelEl = b.querySelector('[data-audio-label]');
      if (labelEl) {
        labelEl.textContent = active
          ? isZh ? '声波律动中' : 'Listening'
          : isZh ? '感受声波' : 'Sound On';
      }
    });
  });
});

/* ==========================================================================
   3. Interactive Tabs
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
   4. Relatable Live 9-Language Bilingual Reader Preview
   ========================================================================== */
const BILINGUAL_DATA = {
  zh: {
    label: '中文 · Side-by-Side',
    q1: '大多数人每周听 10 小时优质播客，却几乎什么都没留下。真正的改变发生在你听完后立刻留住那 3 个核心洞见的瞬间。',
    q2: '出色的创造性工作很少靠加班堆出来，而是靠每天早晨在打开消息之前，守住两小时不被打断的深度专注时间。',
  },
  ja: {
    label: '日本語 · Side-by-Side',
    q1: '多くの人は毎週10時間もの素晴らしいポッドキャストを聴いても、ほとんど忘れてしまいます。聴き終えた直後に3つの気づきを残すだけで世界が変わります。',
    q2: '優れた創造的な仕事は長時間労働からではなく、毎朝メッセージを開く前の邪魔されない2時間を守ることから生まれます。',
  },
  ko: {
    label: '한국어 · Side-by-Side',
    q1: '대부분의 사람들은 매주 10시간씩 훌륭한 팟캐스트를 듣지만 거의 기억하지 못합니다. 들은 직후 핵심 인사이트 3가지만 남겨도 완전히 달라집니다.',
    q2: '뛰어난 창의적 성과는 오래 일하는 데서 나오지 않습니다. 매일 아침 메시지를 확인하기 전 방해받지 않는 2시간을 지키는 데서 나옵니다.',
  },
  es: {
    label: 'Español · Side-by-Side',
    q1: 'La mayoría escucha 10 horas de grandes podcasts a la semana y no retiene casi nada. Todo cambia en cuanto guardas solo tres ideas clave al terminar.',
    q2: 'El gran trabajo creativo rara vez nace de jornadas más largas, sino de proteger dos horas sin interrupciones cada mañana antes de abrir mensajes.',
  },
  fr: {
    label: 'Français · Side-by-Side',
    q1: 'La plupart des gens écoutent 10 heures d’excellents podcasts par semaine sans presque rien retenir. Tout change dès que l’on garde trois idées clés juste après.',
    q2: 'Un grand travail créatif vient rarement d’horaires rallongés, mais de deux heures préservées chaque matin avant même d’ouvrir ses messages.',
  },
  de: {
    label: 'Deutsch · Side-by-Side',
    q1: 'Die meisten hören jede Woche 10 Stunden großartige Podcasts und behalten fast nichts davon. Der Wandel beginnt, sobald man direkt danach drei Kernideen festhält.',
    q2: 'Herausragende kreative Arbeit entsteht selten durch längere Tage, sondern durch zwei geschützte, ungestörte Morgenstunden vor den ersten Nachrichten.',
  },
  pt: {
    label: 'Português · Side-by-Side',
    q1: 'A maioria das pessoas ouve 10 horas de ótimos podcasts por semana e quase não retém nada. A virada acontece ao salvar apenas três aprendizados logo após ouvir.',
    q2: 'Um grande trabalho criativo raramente vem de trabalhar mais horas — vem de proteger duas horas sem interrupções toda manhã antes de abrir mensagens.',
  },
  none: {
    label: 'English Only',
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
   5. Relatable Ask Your Library Demo
   ========================================================================== */
const ASK_QA = {
  habits: {
    badge: '✦ Answered from exact quotes · Tap any timestamp to jump',
    answer:
      'The guest shared three simple daily anchors that compound over years: <strong>(1) Protect the first 2 hours</strong> of the morning before opening email or chat, <strong>(2) Capture 3 takeaways</strong> from everything you listen to or read so ideas actually stick, and <strong>(3) Take a 20-minute phone-free walk</strong> each afternoon to let your subconscious connect dots.',
    citations: ['[12:40] Capture 3 Takeaways', '[27:15] Morning Deep Focus', '[41:08] Phone-Free Walks'],
  },
  burnout: {
    badge: '✦ Found across 2 chapters · Instant audio jump ready',
    answer:
      'Around minute 34, the guest explains that burnout rarely comes from hard work — it comes from <strong>fragmented attention with no visible finish line</strong>. Their rule: define one meaningful outcome before noon, close open tabs, and treat rest as part of the creative cycle rather than a guilt-ridden reward.',
    citations: ['[34:12] Why Burnout Happens', '[38:50] Setting a Clear Finish Line'],
  },
  summary: {
    badge: '✦ 30-second episode overview · Decide before you commit 2 hours',
    answer:
      '<strong>Core Thesis:</strong> Modern knowledge workers don’t suffer from a shortage of information — they suffer from forgetting what they already heard. By pairing deliberate morning focus with a lightweight habit of capturing and revisiting highlights, you get 10× more value from half the input.',
    citations: ['[04:15] Opening Thesis', '[12:40] Why Ideas Fade', '[52:30] Closing Action Plan'],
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
   6. Friendly Notes App Export Preview
   ========================================================================== */
const EXPORT_SAMPLES = {
  notion: `🎙️ Episode Note · Ready for Notion (Formatted Callouts + Toggles)

💡 Key Takeaways
• [12:40] Capture 3 takeaways right after listening so great ideas actually compound.
• [27:15] Protect two uninterrupted morning hours before checking messages.
• [41:08] A 20-minute phone-free walk unlocks your best creative thinking.

▸ Toggle: Full Bilingual Transcript & Chapter Timeline (Synced Timestamps)`,
  obsidian: `---
title: "Deep Focus & Making Ideas Stick"
podcast: "Creative Habits Show"
tags: [podcast, habits, deep-work, creativity]
---

> [!summary] 3-Minute Recap
> True creative momentum comes from protecting morning focus and capturing 3 takeaways from every episode you love.

- [12:40] **[[Active Recall]]** — Capturing 3 takeaways turns passive listening into lasting knowledge.
- [27:15] **[[Deep Focus]]** — Two quiet morning hours beat ten distracted hours.`,
  anki: `Front (Question / Concept)                     | Back (Memorable Answer)
-----------------------------------------------|----------------------------------------------------
What is the "3-Takeaway Rule" for podcasts?    | Write down or save 3 core ideas right after listening so insights compound instead of fading.
Why does a 20-min phone-free walk boost ideas? | It gives your mind quiet space to connect concepts without new notifications interrupting.`,
  readwise: `Highlight                                                                 | Timestamp | Note
--------------------------------------------------------------------------|-----------|--------------------
"Protect two uninterrupted hours every morning before checking messages." | 27:15     | Morning anchor rule
"Capture just three takeaways right after listening."                     | 12:40     | Turning audio to memory`,
  apple: `# Deep Focus & Making Ideas Stick

Key Highlights
1. Capture 3 takeaways right after listening (12:40)
2. Protect two uninterrupted morning hours before checking messages (27:15)
3. Take a 20-minute phone-free walk every afternoon (41:08)

Clean Markdown ready to paste straight into Apple Notes, Bear, or Craft.`,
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
   7. One-Click Copy Buttons (inside Developer Drawer)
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
   8. Scroll Reveal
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
   9. Natural Human Bilingual UI Toggle (EN <-> 中文)
   ========================================================================== */
const I18N = {
  zh: {
    brand_tag: '永久免费',
    nav_why: '为什么用它',
    nav_try: '在线体验',
    nav_how: '怎么用',
    nav_compare: '产品对比',
    nav_get: '免费下载',
    nav_faq: '常见问题',
    nav_demo: '体验 Demo →',
    eyebrow: '永久免费 · 隐私留在本地 · 支持 MAC / IPHONE / 网页',
    hero_h1_1: '听过的好播客，',
    hero_h1_2: '再也不忘。',
    hero_lead:
      '通勤听了 2 小时干货，第二天却忘掉 95%？<strong>PodLocal</strong> 不到 1 分钟就能把任何长播客变成清晰的<strong>双语精读笔记、思维导图和精准定位的 AI 问答</strong>——全部在你自己的 Mac 或 iPhone 上完成。<strong>零月费订阅，不上传隐私。</strong>',
    cta_demo: '免注册体验完整 Demo',
    cta_download: '免费下载',
    cta_audio: '感受声波',
    hud_title: '从声音到长久记忆',
    hud_m1: '01 聆听',
    hud_m2: '02 提炼',
    hud_m3: '03 铭记',
    hud_hint: '点击背景触发声波涟漪 · 向下滚动观看灵感凝结',
    m1_v: '不到 1 分钟',
    m1_l: '把 1 小时播客变成清晰要点与思维导图',
    m2_v: '¥0 / 月',
    m2_l: '告别每月百元订阅，一年轻松省下 ¥1,500+',
    m3_v: '9 种语言',
    m3_l: '英文、日文等全球好节目，中英对照轻松听懂',
    m4_v: '100% 属于你',
    m4_l: '留在自己设备 · 一键同步 Notion / Obsidian / Anki',
    why_kicker: '01 · 你是不是也遇到过？',
    why_title: '好播客全是干货，只是普通播放器帮不了你留住它。',
    why_desc: 'PodLocal 的每一个细节，都只为解决听播客时最让人头疼的四个瞬间。',
    p1_before: '“通勤时听了 2 小时神级访谈，频频点头……结果第二天早晨一句金句都想不起来。”',
    p1_tag: '✦ 一眼抓住重点',
    p1_h: '自动生成核心要点、章节时间轴与思维导图。',
    p1_p: '3 分钟复盘 2 小时精华。每一期节目都会自动整理出结构化笔记、交互思维导图和带时间戳的精彩金句。',
    p2_before: '“只是想看个播客笔记，为什么每个月都要交一两百块会员费，停费还带不走？”',
    p2_tag: '✦ 告别月费订阅',
    p2_h: '永久免费，笔记直接存进你最常用的知识库。',
    p2_p: '别再按月租用你自己的灵感。PodLocal 在你的设备上免费运行，一键导出到 Notion、Obsidian、Readwise、Anki 与苹果备忘录。',
    p3_before: '“想听顶尖的英文、日文播客，但语速太快，一走神就错过了最精彩的部分。”',
    p3_tag: '✦ 无痛双语精读',
    p3_h: '9 语种实时对照，顺手把生词和金句变成记忆卡。',
    p3_p: '支持双语同步字幕与中英对照精读，还能一键生成 Anki 闪卡——边听全球好节目，边自然提升外语和认知。',
    p4_before: '“前几周有个嘉宾分享过特别棒的方法……到底是在哪一期、第几分钟说的来着？”',
    p4_tag: '✦ 随时问你的播客库',
    p4_h: '像问朋友一样提问，一点直接跳到原声那一秒。',
    p4_p: '无论问单期还是问整个播客库，AI 都会给出有据可查的回答，并附上可点击的 [14:32] 时间戳，一点立刻播放原话。',
    exp_kicker: '02 · 10 秒上手体验',
    exp_title: '看看 2 小时的好播客，在 PodLocal 里长什么样。',
    exp_desc: '直接在下面切换双语翻译、试着问一个问题、看看 Mac 和 iPhone 界面，或预览导出到 Notion / Obsidian 的效果。',
    tab_bi: '🌐 双语精读',
    tab_ask: '✦ AI 问答跳转',
    tab_screens: '📱 Mac 与 iPhone 界面',
    tab_notes: '📝 导出到常用笔记',
    open_full_demo: '进入完整 Demo ↗',
    demo_bar_text: '<strong>想亲自点一点完整版？</strong>免注册、零安装，在浏览器直接体验 2 期完整双语播客、思维导图、同步音频与导出。',
    demo_bar_btn: '进入完整交互 Demo →',
    how_kicker: '03 · 三步搞定，毫无门槛',
    how_title: '从一条播客链接到永久笔记，只需三步。',
    how_desc: '不用折腾配置，不用放弃你原本在用的播客软件，也不用把私人录音上传到云端。',
    s1_h: '选任何你爱听的节目',
    s1_p: '直接在 PodLocal 里搜索节目，或粘贴来自 <strong>小宇宙、苹果播客、Spotify、YouTube、Overcast、Substack</strong> 的链接——甚至直接拖入你的会议或语音备忘录。',
    s2_h: '不到 1 分钟，在自己设备上整理完成',
    s2_p: '在 Mac 上约 45 秒即可本地转写完 1 小时播客（无需云端排队、无需注册账号），自动提炼要点、章节、导图与双语翻译。',
    s3_h: '精读、提问，永久留在你的笔记里',
    s3_p: '随时向 AI 追问并一键跳听原声，或一键发送到 <strong>Notion、Obsidian、Readwise、Anki、Logseq 或苹果备忘录</strong>，离线也能随时查阅。',
    cmp_kicker: '04 · 为什么大家从付费软件换过来',
    cmp_title: '付费 AI 播客软件的好用体验，这次不再收你月费。',
    cmp_desc: '只看普通听众日常真正在乎的几件事。',
    ins_kicker: '05 · 30 秒免费开始',
    ins_title: '零注册试用，双击即用。',
    ins_desc: '先在浏览器体验，或者免费下载 Mac 桌面版与 iPhone 客户端。',
    dl1_h: '浏览器直接体验',
    dl1_p: '不用下载、不用注册，现在就点开体验完整的双语精读、思维导图、AI 问答与导出。',
    dl1_btn: '进入在线 Demo →',
    dl2_h: '下载 Mac 桌面版',
    dl2_p: '解压双击 <strong>PodLocal.app</strong> 就能用——不用敲任何代码。1 小时播客在 Mac 上约 45 秒本地整理完毕。',
    dl2_btn: '免费下载 Mac 版 ↗',
    dl3_h: 'iPhone 手机客户端',
    dl3_p: '通勤路上看实时双语字幕、一键截取高光金句、逛全球热门榜单，支持离线收听与系统分享导入。',
    dl3_btn: '查看 iPhone 使用指南 →',
    dev_summary: '⚙️ 开发者、自托管与 AI Agent 专区（命令行 · Docker · 本地模型 · 技术指标）',
    faq_kicker: '06 · 常见问题',
    faq_title: '开始前，你想知道的都在这里。',
    final_h2: '下一期让你拍案叫绝的播客，别再让它明天就忘掉。',
    final_p: '免注册在浏览器体验完整功能，或免费下载 Mac 与 iPhone 客户端。',
    final_cta1: '✨ 免注册体验完整 Demo',
    final_cta2: '免费下载',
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
