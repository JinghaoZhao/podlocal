import { AcousticSculpture } from './scene.js';

const langCode = (document.documentElement.lang || 'en').toLowerCase().slice(0, 2);
const prefersReducedMotion =
  typeof window !== 'undefined' &&
  window.matchMedia &&
  window.matchMedia('(prefers-reduced-motion: reduce)').matches;

function detectPlatformClass() {
  try {
    const ua = navigator.userAgent || '';
    const isIOS = /iPhone|iPad|iPod/i.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
    if (isIOS) {
      document.documentElement.classList.add('is-ios');
    }
  } catch (_) {}
}

function getDemoBasePath() {
  const path = window.location.pathname || '/';
  const isSubLocale = /^\/(zh|ja|ko|es|fr|de|pt)(\/|$)/.test(path);
  return isSubLocale ? '../demo/' : './demo/';
}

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
  const labelOff = toggleBtn.dataset.labelOff || 'Sound';
  const labelOn = toggleBtn.dataset.labelOn || 'Sound On';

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
      btn.setAttribute('aria-selected', active ? 'true' : 'false');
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
        btn.setAttribute('aria-selected', active ? 'true' : 'false');
        btn.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      renderItem(index);
      pulse(0.65);
    });
  });
}

function initTimestampButtons() {
  const demoBase = getDemoBasePath();

  document.addEventListener('click', (event) => {
    const target = event.target;
    if (!(target instanceof Element)) return;
    const btn = target.closest('.ts-btn');
    if (!(btn instanceof HTMLButtonElement)) return;

    pulse(0.9);
    const ts = (btn.dataset.ts || '').trim();
    const dest = ts ? `${demoBase}?t=${encodeURIComponent(ts)}` : demoBase;
    window.location.href = dest;
  });
}

function initMobileNav() {
  const header = document.querySelector('.nav-header');
  const toggle = document.querySelector('[data-nav-toggle]');
  const drawer = document.getElementById('mobile-drawer');
  if (!header || !toggle || !drawer) return;

  const setOpen = (open) => {
    header.classList.toggle('is-menu-open', open);
    toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    drawer.hidden = !open;
  };

  toggle.addEventListener('click', (event) => {
    event.stopPropagation();
    setOpen(!header.classList.contains('is-menu-open'));
  });

  drawer.querySelectorAll('a').forEach((link) => {
    link.addEventListener('click', () => setOpen(false));
  });

  document.addEventListener('click', (event) => {
    if (header.classList.contains('is-menu-open') && !header.contains(event.target)) {
      setOpen(false);
    }
  });

  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && header.classList.contains('is-menu-open')) {
      setOpen(false);
      toggle.focus();
    }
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

function initHeaderScroll() {
  const header = document.querySelector('.nav-header');
  if (!header) return;
  const sync = () => {
    header.classList.toggle('is-scrolled', window.scrollY > 24);
  };
  sync();
  window.addEventListener('scroll', sync, { passive: true });
}

function initLanguageMenu() {
  const menu = document.querySelector('.lang-menu');
  const trigger = document.querySelector('[data-lang-trigger]');
  if (!menu || !trigger) return;

  const setOpen = (open) => {
    menu.classList.toggle('is-open', open);
    trigger.setAttribute('aria-expanded', open ? 'true' : 'false');
  };

  trigger.addEventListener('click', (event) => {
    event.stopPropagation();
    setOpen(!menu.classList.contains('is-open'));
  });

  document.addEventListener('click', (event) => {
    if (menu.classList.contains('is-open') && !menu.contains(event.target)) {
      setOpen(false);
    }
  });

  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && menu.classList.contains('is-open')) {
      setOpen(false);
      trigger.focus();
    }
  });

  menu.querySelectorAll('[data-set-lang]').forEach((link) => {
    link.addEventListener('click', () => {
      try {
        window.localStorage.setItem('podlocal_lang', link.dataset.setLang || 'en');
      } catch (_) {}
    });
  });
}

function initDownloadFollowToast() {
  const links = document.querySelectorAll('a[href*="releases/latest/download/"]');
  if (!links.length) return;

  const isZh = (document.documentElement.lang || '').toLowerCase().startsWith('zh');

  const showToast = () => {
    let toast = document.getElementById('podlocal-dl-toast');
    if (toast) return;
    toast = document.createElement('aside');
    toast.id = 'podlocal-dl-toast';
    toast.setAttribute('role', 'status');
    toast.setAttribute('aria-live', 'polite');
    toast.style.cssText = [
      'position:fixed',
      'right:20px',
      'bottom:20px',
      'z-index:9999',
      'max-width:360px',
      'padding:14px 16px',
      'border-radius:14px',
      'background:rgba(13,28,44,0.96)',
      'color:#f5f3ee',
      'border:1px solid rgba(218,234,248,0.18)',
      'box-shadow:0 16px 40px rgba(0,0,0,0.32)',
      'backdrop-filter:blur(14px)',
      '-webkit-backdrop-filter:blur(14px)',
      'font-size:13.5px',
      'line-height:1.5',
    ].join(';');

    const msg = isZh
      ? '开始下载 PodLocal（100% 免费开源 MIT）。如果帮你省下了每月 $20 订阅费：'
      : 'Downloading PodLocal — 100% free & MIT open source. If it saves you $20/mo:';
    const starText = isZh ? '⭐ 去 GitHub 点个 Star' : '⭐ Star on GitHub';
    const followText = isZh ? 'GitHub 关注 @JinghaoZhao' : 'Follow @JinghaoZhao on GitHub';

    toast.innerHTML =
      '<div style="display:flex;justify-content:space-between;align-items:flex-start;gap:10px;">' +
      '<span>' + msg + '</span>' +
      '<button type="button" aria-label="Close" style="background:none;border:0;color:#a9bccd;font-size:18px;line-height:1;cursor:pointer;padding:0 2px;">×</button>' +
      '</div>' +
      '<div style="display:flex;flex-wrap:wrap;gap:8px;margin-top:10px;">' +
      '<a href="https://github.com/JinghaoZhao/podlocal" target="_blank" rel="noopener noreferrer" style="display:inline-flex;align-items:center;padding:6px 11px;border-radius:8px;background:#f59e0b;color:#111827;font-weight:600;text-decoration:none;font-size:12.5px;">' + starText + '</a>' +
      '<a href="https://github.com/JinghaoZhao" target="_blank" rel="noopener noreferrer" style="display:inline-flex;align-items:center;padding:6px 11px;border-radius:8px;background:rgba(255,255,255,0.1);color:#f5f3ee;font-weight:600;text-decoration:none;font-size:12.5px;">' + followText + '</a>' +
      '</div>';

    const closeBtn = toast.querySelector('button');
    if (closeBtn) closeBtn.addEventListener('click', () => toast.remove());
    document.body.appendChild(toast);
  };

  links.forEach((link) => {
    link.addEventListener('click', () => {
      window.setTimeout(showToast, 450);
    });
  });
}

function boot() {
  detectPlatformClass();
  initScene();
  initHeaderScroll();
  initAudioToggle();
  initLanguageMenu();
  initMobileNav();
  initCanvasTapRipple();
  initBilingualDemo();
  initAskDemo();
  initTimestampButtons();
  initScrollReveal();
  initDownloadFollowToast();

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
