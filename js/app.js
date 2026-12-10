import { AcousticSculpture } from './scene.js';

const isZh = (document.documentElement.lang || '').toLowerCase().startsWith('zh');
const prefersReducedMotion =
  typeof window !== 'undefined' &&
  window.matchMedia &&
  window.matchMedia('(prefers-reduced-motion: reduce)').matches;

let sculpture = null;

function initScene() {
  const canvas = document.getElementById('acoustic-canvas');
  if (!canvas) return;
  try {
    sculpture = new AcousticSculpture(canvas);
  } catch (err) {
    // Gracefully degrade when WebGL is unavailable; keep all UI interactive.
    console.warn('[PodLocal] 3D scene unavailable:', err);
  }
}

function pulse(strength = 0.8) {
  if (sculpture && typeof sculpture.triggerPulse === 'function') {
    sculpture.triggerPulse(strength);
  }
}

function initAudioToggle() {
  const toggleBtn = document.querySelector('[data-audio-toggle]');
  if (!toggleBtn) return;

  const labelEl = toggleBtn.querySelector('[data-audio-label]');
  const labelOff = toggleBtn.dataset.labelOff || (isZh ? '声音' : 'Sound');
  const labelOn = toggleBtn.dataset.labelOn || (isZh ? '声音开' : 'Sound On');

  toggleBtn.addEventListener('click', async () => {
    if (!sculpture || typeof sculpture.toggleAudio !== 'function') return;
    try {
      const playing = await sculpture.toggleAudio();
      toggleBtn.classList.toggle('is-active', Boolean(playing));
      toggleBtn.setAttribute('aria-pressed', playing ? 'true' : 'false');
      if (labelEl) {
        labelEl.textContent = playing ? labelOn : labelOff;
      }
      if (playing) {
        pulse(1.0);
      }
    } catch (err) {
      console.warn('[PodLocal] Audio toggle failed:', err);
    }
  });
}

function initCanvasTapRipple() {
  const interactiveSelector = 'a, button, summary, input, textarea, select, [role="button"]';
  document.addEventListener('pointerdown', (event) => {
    if (event.button && event.button !== 0) return;
    const target = event.target;
    if (target instanceof Element && target.closest(interactiveSelector)) {
      return;
    }
    pulse(0.75);
  });
}

function initBilingualDemo() {
  const pills = Array.from(document.querySelectorAll('[data-lang-pick]'));
  const transEl = document.getElementById('bilingual-trans');
  if (!pills.length || !transEl) return;

  const selectPill = (pill) => {
    pills.forEach((btn) => {
      const active = btn === pill;
      btn.classList.toggle('is-active', active);
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    });

    const nextText = (pill.dataset.trans || '').trim();
    const nextLang = pill.dataset.langCode || '';

    if (!nextText) {
      transEl.textContent = '';
      transEl.hidden = true;
    } else {
      transEl.hidden = false;
      transEl.textContent = nextText;
      if (nextLang) {
        transEl.setAttribute('lang', nextLang);
      } else {
        transEl.removeAttribute('lang');
      }
    }
    pulse(0.55);
  };

  pills.forEach((pill) => {
    pill.addEventListener('click', () => selectPill(pill));
  });
}

function initAskDemo() {
  const dataEl = document.getElementById('ask-data');
  const pills = Array.from(document.querySelectorAll('[data-ask-pick]'));
  const answerEl = document.getElementById('ask-answer');
  const citesEl = document.getElementById('ask-cites');
  if (!dataEl || !pills.length || !answerEl || !citesEl) return;

  let items = [];
  try {
    items = JSON.parse(dataEl.textContent || '[]');
  } catch (err) {
    console.warn('[PodLocal] Invalid ask-data JSON:', err);
    return;
  }

  const renderItem = (index) => {
    const entry = items[index];
    if (!entry) return;

    answerEl.textContent = entry.answer || '';
    citesEl.textContent = '';

    const cites = Array.isArray(entry.cites) ? entry.cites : [];
    cites.forEach((cite) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'ts-btn';
      btn.dataset.ts = cite.time || '';
      btn.textContent = cite.label || `[${cite.time}]`;
      citesEl.appendChild(btn);
    });
  };

  pills.forEach((pill) => {
    pill.addEventListener('click', () => {
      const index = Number.parseInt(pill.dataset.askPick || '0', 10);
      pills.forEach((btn) => {
        const active = btn === pill;
        btn.classList.toggle('is-active', active);
        btn.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      renderItem(index);
      pulse(0.65);
    });
  });
}

function initTimestampButtons() {
  const timers = new WeakMap();
  const playingPrefix = isZh ? '正在播放 ' : 'Playing ';

  document.addEventListener('click', (event) => {
    const target = event.target;
    if (!(target instanceof Element)) return;
    const btn = target.closest('.ts-btn');
    if (!(btn instanceof HTMLButtonElement)) return;

    pulse(1.0);

    if (!btn.dataset.origLabel) {
      btn.dataset.origLabel = btn.textContent || '';
    }
    const ts = btn.dataset.ts || btn.dataset.origLabel;

    const prevTimer = timers.get(btn);
    if (prevTimer) {
      window.clearTimeout(prevTimer);
    }

    btn.setAttribute('aria-pressed', 'true');
    btn.textContent = `▶ ${playingPrefix}[${ts}]`;

    const timer = window.setTimeout(() => {
      btn.textContent = btn.dataset.origLabel || `[${ts}]`;
      btn.removeAttribute('aria-pressed');
      timers.delete(btn);
    }, 1800);

    timers.set(btn, timer);
  });
}

function initScrollReveal() {
  const targets = Array.from(document.querySelectorAll('.reveal'));
  if (!targets.length) return;

  if (prefersReducedMotion || typeof IntersectionObserver === 'undefined') {
    targets.forEach((el) => el.classList.add('is-visible'));
    return;
  }

  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.12, rootMargin: '0px 0px -36px 0px' }
  );

  targets.forEach((el) => observer.observe(el));
}

function boot() {
  initScene();
  initAudioToggle();
  initCanvasTapRipple();
  initBilingualDemo();
  initAskDemo();
  initTimestampButtons();
  initScrollReveal();

  window.addEventListener('pagehide', () => {
    if (sculpture && typeof sculpture.dispose === 'function') {
      sculpture.dispose();
    }
  });
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', boot, { once: true });
} else {
  boot();
}
