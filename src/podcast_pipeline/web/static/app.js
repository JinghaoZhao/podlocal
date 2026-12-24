/* ============================================================================
   PodLocal — Interactive Local Podwise SPA
   Zero dependencies · XSS-safe DOM rendering · Dual Live-API & Static Demo Mode
   ============================================================================ */

(() => {
  "use strict";

  const IS_STATIC = Boolean(window.PODLOCAL_STATIC_MODE);
  const SPEED_STEPS = [1.0, 1.25, 1.5, 1.75, 2.0];
  const SPEAKER_COLORS = [
    "#7C3AED",
    "#0EA5E9",
    "#10B981",
    "#F59E0B",
    "#EC4899",
    "#6366F1",
  ];

  const PLATFORM_LABELS = {
    apple_podcasts: "Apple Podcasts",
    xiaoyuzhou: "小宇宙",
    spotify: "Spotify",
    youtube: "YouTube",
    rss: "RSS Feed",
    local: "Local Audio",
    overcast: "Overcast",
    pocket_casts: "Pocket Casts",
    castro: "Castro",
    substack: "Substack",
    podbean: "Podbean",
    castbox: "Castbox",
    transistor: "Transistor",
    buzzsprout: "Buzzsprout",
    snipd: "Snipd",
    web: "Web Podcast",
  };

  const TARGET_LANG_LABELS = {
    none: { short: "None", native: "None" },
    zh: { short: "ZH", native: "中文" },
    en: { short: "EN", native: "English" },
    ja: { short: "JA", native: "日本語" },
    ko: { short: "KO", native: "한국어" },
    es: { short: "ES", native: "Español" },
    fr: { short: "FR", native: "Français" },
    de: { short: "DE", native: "Deutsch" },
    pt: { short: "PT", native: "Português" },
  };

  function getLangMeta(code) {
    const clean = String(code || "zh").toLowerCase().split("-")[0];
    return TARGET_LANG_LABELS[clean] || { short: clean.toUpperCase().slice(0, 2) || "ZH", native: clean.toUpperCase() };
  }

  const state = {
    episodes: [],
    episodesCache: new Map(), // used in static mode & fast switching
    activeEpisodeId: null,
    activeEpisode: null,
    langMode: "bilingual", // "bilingual" | "en" | "zh"
    speakerFilter: "ALL",
    transcriptQuery: "",
    activeTurnIndex: -1,
    speedIndex: 0,
    logicalTime: 0, // tracks logical episode second even when demo WAV is shorter
    demoMode: false,
    askOpen: false,
    askBusy: false,
    askScope: "episode", // "episode" | "library"
    askHistoryByEpisode: new Map(),
    askHistoryLibrary: [],
    modalTab: "discover",
    settingsData: null,
    selectedProviderId: "ollama",
    clearSavedKeyFlag: false,
    discoverCurrentFeed: null,
    jobPollTimer: null,
    searchDebounce: null,
    toastTimer: null,
  };

  // DOM refs
  const $ = (id) => document.getElementById(id);
  const els = {
    sidebar: $("sidebar"),
    sidebarToggle: $("sidebar-toggle"),
    themeToggle: $("theme-toggle"),
    globalSearchInput: $("global-search-input"),
    globalSearchResults: $("global-search-results"),
    addPodcastBtn: $("add-podcast-btn"),
    discoverPodcastBtn: $("discover-podcast-btn"),
    libraryCount: $("library-count"),
    episodeList: $("episode-list"),
    modeIndicator: $("mode-indicator"),
    topbarBreadcrumb: $("topbar-breadcrumb"),
    demoBannerChip: $("demo-banner-chip"),
    topbarSettingsBtn: $("topbar-settings-btn"),
    topbarAskBtn: $("topbar-ask-btn"),
    readerScroll: $("reader-scroll"),
    readerContainer: $("reader-container"),
    askDrawer: $("ask-drawer"),
    askDrawerHeading: $("ask-drawer-heading"),
    askModePill: $("ask-mode-pill"),
    askDrawerSub: $("ask-drawer-sub"),
    askScopeBar: $("ask-scope-bar"),
    askScopeEpisodeBtn: $("ask-scope-episode"),
    askScopeLibraryBtn: $("ask-scope-library"),
    askScopeCount: $("ask-scope-count"),
    askClearBtn: $("ask-clear-btn"),
    askCloseBtn: $("ask-close-btn"),
    askMessages: $("ask-messages"),
    askForm: $("ask-form"),
    askInput: $("ask-input"),
    askSendBtn: $("ask-send-btn"),
    playerDock: $("player-dock"),
    audioEl: $("audio-el"),
    playerCover: $("player-cover"),
    playerTitle: $("player-title"),
    playerChapterText: $("player-chapter-text"),
    btnBack15: $("btn-back-15"),
    btnPlayPause: $("btn-play-pause"),
    btnFwd15: $("btn-fwd-15"),
    playerSeek: $("player-seek"),
    playerTimeCurrent: $("player-time-current"),
    playerTimeTotal: $("player-time-total"),
    btnSpeed: $("btn-speed"),
    demoAudioNote: $("demo-audio-note"),
    addModalBackdrop: $("add-modal-backdrop"),
    closeModalBtn: $("close-modal-btn"),
    cancelModalBtn: $("cancel-modal-btn"),
    closeStaticModalBtn: $("close-static-modal-btn"),
    modalTabs: $("modal-tabs"),
    discoverPanel: $("discover-panel"),
    discoverStaticNote: $("discover-static-note"),
    discoverSearchForm: $("discover-search-form"),
    discoverQueryInput: $("discover-query-input"),
    discoverCountrySelect: $("discover-country-select"),
    discoverSearchBtn: $("discover-search-btn"),
    discoverChips: $("discover-chips"),
    discoverResults: $("discover-results"),
    discoverEpisodesView: $("discover-episodes-view"),
    discoverBackBtn: $("discover-back-btn"),
    discoverEpShowTitle: $("discover-ep-show-title"),
    discoverEpShowSub: $("discover-ep-show-sub"),
    discoverSubFeedBtn: $("discover-sub-feed-btn"),
    discoverEpisodesList: $("discover-episodes-list"),
    addPodcastForm: $("add-podcast-form"),
    feedsPanel: $("feeds-panel"),
    feedUrlInput: $("feed-url-input"),
    addFeedBtn: $("add-feed-btn"),
    opmlFileInput: $("opml-file-input"),
    opmlTextInput: $("opml-text-input"),
    importOpmlBtn: $("import-opml-btn"),
    feedsCount: $("feeds-count"),
    feedsList: $("feeds-list"),
    staticDemoInstallBox: $("static-demo-install-box"),
    staticAddNotice: $("static-add-notice"),
    bookmarkletLink: $("bookmarklet-link"),
    jobUrlInput: $("job-url-input"),
    jobBackendSelect: $("job-backend-select"),
    jobLlmSelect: $("job-llm-select"),
    jobTargetLangSelect: $("job-target-lang-select"),
    startJobBtn: $("start-job-btn"),
    jobProgressBox: $("job-progress-box"),
    jobStageLabel: $("job-stage-label"),
    jobPercent: $("job-percent"),
    jobProgressFill: $("job-progress-fill"),
    jobLog: $("job-log"),
    settingsModalBackdrop: $("settings-modal-backdrop"),
    closeSettingsBtn: $("close-settings-btn"),
    cancelSettingsBtn: $("cancel-settings-btn"),
    settingsForm: $("settings-form"),
    settingsStaticBanner: $("settings-static-banner"),
    settingsRuntimeDoctor: $("settings-runtime-doctor"),
    settingsPresetGrid: $("settings-preset-grid"),
    settingsProviderName: $("settings-provider-name"),
    settingsProviderBadge: $("settings-provider-badge"),
    settingsProviderDesc: $("settings-provider-desc"),
    settingsKeyLink: $("settings-key-link"),
    settingsSetupHint: $("settings-setup-hint"),
    settingsModelInput: $("settings-model-input"),
    settingsModelChips: $("settings-model-chips"),
    settingsBaseUrlInput: $("settings-baseurl-input"),
    settingsApiKeyField: $("settings-apikey-field"),
    settingsSavedKeyBadge: $("settings-saved-key-badge"),
    settingsApiKeyInput: $("settings-apikey-input"),
    settingsClearKeyBtn: $("settings-clear-key-btn"),
    settingsKeylessNote: $("settings-keyless-note"),
    settingsTestBtn: $("settings-test-btn"),
    settingsTestStatus: $("settings-test-status"),
    settingsTargetLang: $("settings-target-lang"),
    saveSettingsBtn: $("save-settings-btn"),
    toast: $("toast"),
  };

  // --------------------------------------------------------------------------
  // Escaping & Formatting Helpers (Strict XSS Prevention)
  // --------------------------------------------------------------------------

  function escapeHtml(str) {
    if (str === null || str === undefined) return "";
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function safeUrl(url) {
    if (!url) return "";
    const s = String(url).trim();
    if (
      s.startsWith("https://") ||
      s.startsWith("http://") ||
      s.startsWith("/") ||
      s.startsWith("./") ||
      s.startsWith("data:image/svg+xml") ||
      s.startsWith("data:image/png")
    ) {
      return s;
    }
    return "";
  }

  function formatTime(totalSeconds) {
    const sec = Math.max(0, Math.floor(Number(totalSeconds) || 0));
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    const s = sec % 60;
    const pad = (n) => String(n).padStart(2, "0");
    return h > 0 ? `${pad(h)}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
  }

  function speakerColor(name) {
    let hash = 0;
    const str = String(name || "S");
    for (let i = 0; i < str.length; i++) {
      hash = (hash * 31 + str.charCodeAt(i)) >>> 0;
    }
    return SPEAKER_COLORS[hash % SPEAKER_COLORS.length];
  }

  function speakerInitial(name) {
    const clean = String(name || "S").trim();
    return clean ? clean.charAt(0).toUpperCase() : "S";
  }

  function highlightMatch(text, query) {
    const safe = escapeHtml(text || "");
    const q = (query || "").trim();
    if (!q) return safe;
    const escapedQ = q.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const re = new RegExp(`(${escapedQ})`, "gi");
    return safe.replace(re, "<mark>$1</mark>");
  }

  function showToast(message) {
    els.toast.textContent = message;
    els.toast.classList.remove("hidden");
    clearTimeout(state.toastTimer);
    state.toastTimer = setTimeout(() => {
      els.toast.classList.add("hidden");
    }, 2600);
  }

  function maybeShowAhaStarBanner() {
    if (IS_STATIC) return;
    try {
      if (window.localStorage.getItem("podlocal_star_aha_dismissed_v1") === "1") return;
      if (document.getElementById("podlocal-aha-star-banner")) return;
      const bar = document.createElement("div");
      bar.id = "podlocal-aha-star-banner";
      bar.setAttribute("role", "status");
      bar.style.cssText = [
        "position:fixed",
        "right:18px",
        "bottom:72px",
        "z-index:9998",
        "max-width:340px",
        "padding:12px 14px",
        "border-radius:12px",
        "background:var(--bg-elevated, #111827)",
        "color:var(--text-primary, #f9fafb)",
        "border:1px solid var(--border-subtle, rgba(139,92,246,0.35))",
        "box-shadow:0 12px 32px rgba(0,0,0,0.24)",
        "font-size:13px",
        "line-height:1.45",
      ].join(";");
      bar.innerHTML =
        '<div style="display:flex;justify-content:space-between;align-items:flex-start;gap:10px;">' +
        "<span>Episode ready locally. Enjoying free open-source PodLocal?</span>" +
        '<button type="button" aria-label="Dismiss" style="background:none;border:0;color:inherit;opacity:0.7;font-size:16px;line-height:1;cursor:pointer;padding:0 2px;">×</button>' +
        "</div>" +
        '<div style="margin-top:9px;display:flex;gap:8px;">' +
        '<a href="https://github.com/JinghaoZhao/podlocal" target="_blank" rel="noopener noreferrer" style="display:inline-flex;align-items:center;gap:5px;padding:5px 10px;border-radius:7px;background:#7c3aed;color:#fff;font-weight:600;text-decoration:none;font-size:12px;">★ Star on GitHub ↗</a>' +
        "</div>";
      const dismiss = () => {
        try {
          window.localStorage.setItem("podlocal_star_aha_dismissed_v1", "1");
        } catch (_) {}
        bar.remove();
      };
      const btn = bar.querySelector("button");
      const link = bar.querySelector("a");
      if (btn) btn.addEventListener("click", dismiss);
      if (link) link.addEventListener("click", () => window.setTimeout(dismiss, 300));
      document.body.appendChild(bar);
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // Theme Management (Light / Dark + ?theme=dark URL override)
  // --------------------------------------------------------------------------

  function initTheme() {
    const params = new URLSearchParams(window.location.search);
    const urlTheme = params.get("theme");
    const saved = localStorage.getItem("podlocal-theme");
    const prefersDark =
      window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
    const theme =
      urlTheme === "dark" || urlTheme === "light"
        ? urlTheme
        : saved || (prefersDark ? "dark" : "light");
    applyTheme(theme, false);
  }

  function applyTheme(theme, persist = true) {
    document.documentElement.setAttribute("data-theme", theme);
    if (persist) {
      try {
        localStorage.setItem("podlocal-theme", theme);
      } catch (_) {}
    }
  }

  function toggleTheme() {
    const current = document.documentElement.getAttribute("data-theme") || "light";
    applyTheme(current === "dark" ? "light" : "dark", true);
  }

  // --------------------------------------------------------------------------
  // API Abstraction (Live Local Server vs Static GitHub Pages Demo)
  // --------------------------------------------------------------------------

  async function apiListEpisodes() {
    const url = IS_STATIC ? "./data/episodes.json" : "/api/episodes";
    const resp = await fetch(url);
    if (!resp.ok) throw new Error(`Failed to load episodes (${resp.status})`);
    return resp.json();
  }

  async function apiGetEpisode(episodeId) {
    if (IS_STATIC && state.episodesCache.has(episodeId)) {
      return state.episodesCache.get(episodeId);
    }
    const url = IS_STATIC
      ? `./data/episodes/${encodeURIComponent(episodeId)}.json`
      : `/api/episodes/${encodeURIComponent(episodeId)}`;
    const resp = await fetch(url);
    if (!resp.ok) throw new Error(`Failed to load episode (${resp.status})`);
    const data = await resp.json();
    state.episodesCache.set(episodeId, data);
    return data;
  }

  async function apiSearch(query) {
    const q = (query || "").trim();
    if (!q) return { query: "", total_hits: 0, results: [] };
    if (!IS_STATIC) {
      const resp = await fetch(`/api/search?q=${encodeURIComponent(q)}`);
      if (!resp.ok) throw new Error("Search failed");
      return resp.json();
    }
    // Client-side search across all static demo episodes
    const qLow = q.toLowerCase();
    const hits = [];
    const makeSnippet = (txt) => {
      const s = String(txt || "");
      const idx = s.toLowerCase().indexOf(qLow);
      if (idx < 0) return s.slice(0, 170);
      const st = Math.max(0, idx - 55);
      const en = Math.min(s.length, idx + q.length + 95);
      return `${st > 0 ? "…" : ""}${s.slice(st, en).trim()}${en < s.length ? "…" : ""}`;
    };

    for (const card of state.episodes) {
      const ep = await apiGetEpisode(card.episode_id);
      const notes = ep.notes || {};
      const addHit = (section, text, extra = {}) => {
        if (hits.length >= 30) return;
        hits.push({
          episode_id: ep.episode_id,
          episode_title: card.title,
          podcast_title: card.podcast_title,
          section,
          snippet: makeSnippet(text),
          ...extra,
        });
      };
      if ((notes.summary?.text || "").toLowerCase().includes(qLow)) {
        addHit("summary", notes.summary.text);
      } else if ((notes.summary?.translation || "").toLowerCase().includes(qLow)) {
        addHit("summary", notes.summary.translation);
      }
      for (const tk of notes.takeaways || []) {
        if ((tk.text || "").toLowerCase().includes(qLow)) addHit("takeaways", tk.text);
        else if ((tk.translation || "").toLowerCase().includes(qLow)) addHit("takeaways", tk.translation);
      }
      for (const qa of notes.qas || []) {
        const blob = `${qa.question || ""} ${qa.answer || ""} ${qa.question_zh || ""} ${qa.answer_zh || ""}`;
        if (blob.toLowerCase().includes(qLow)) {
          addHit("qas", `${qa.question} — ${qa.answer}`, { time: qa.timestamp, start: qa.start });
        }
      }
      for (const kw of notes.keywords || []) {
        const blob = `${kw.term || ""} ${kw.description || ""} ${kw.term_zh || ""} ${kw.description_zh || ""}`;
        if (blob.toLowerCase().includes(qLow)) addHit("keywords", `${kw.term}: ${kw.description}`);
      }
      for (const hl of notes.highlights || []) {
        if ((hl.text || "").toLowerCase().includes(qLow) || (hl.translation || "").toLowerCase().includes(qLow)) {
          addHit("highlights", (hl.text || "").toLowerCase().includes(qLow) ? hl.text : hl.translation, {
            speaker: hl.speaker,
            time: hl.time,
            start: hl.start,
          });
        }
      }
      for (const ch of notes.chapters || []) {
        for (const t of ch.turns || []) {
          if ((t.text || "").toLowerCase().includes(qLow) || (t.translation || "").toLowerCase().includes(qLow)) {
            addHit("transcript", (t.text || "").toLowerCase().includes(qLow) ? t.text : t.translation, {
              speaker: t.speaker,
              time: t.time,
              start: t.start,
            });
          }
        }
      }
    }
    return { query: q, total_hits: hits.length, results: hits };
  }

  function getExportUrl(episode, fmt, inline = false) {
    if (IS_STATIC && episode.static_exports && episode.static_exports[fmt]) {
      return episode.static_exports[fmt];
    }
    const base = `/api/episodes/${encodeURIComponent(episode.episode_id)}/export/${encodeURIComponent(fmt)}`;
    return inline ? `${base}?inline=1` : base;
  }

  // --------------------------------------------------------------------------
  // Sidebar Episode List Rendering
  // --------------------------------------------------------------------------

  function renderEpisodeList() {
    els.libraryCount.textContent = String(state.episodes.length);
    if (!state.episodes.length) {
      els.episodeList.innerHTML = `<div class="empty-state">No episodes yet.<br/>Click <strong>+ Add Podcast</strong> to transcribe your first show.</div>`;
      return;
    }

    els.episodeList.innerHTML = state.episodes
      .map((ep) => {
        const active = ep.episode_id === state.activeEpisodeId ? "is-active" : "";
        const cover = safeUrl(ep.cover_url);
        const origShort = getLangMeta(ep.primary_language || "en").short;
        const tgtShort = getLangMeta(ep.target_language || "zh").short;
        const langBadge = ep.is_bilingual
          ? `<span class="mini-pill pill-bilingual">${escapeHtml(origShort)}↔${escapeHtml(tgtShort)}</span>`
          : `<span class="mini-pill pill-zh">${escapeHtml(origShort)}</span>`;
        const demoBadge = ep.is_demo ? `<span class="mini-pill pill-demo">Demo</span>` : "";
        return `
          <button class="episode-item ${active}" type="button" data-episode-id="${escapeHtml(ep.episode_id)}" role="option" aria-selected="${active ? "true" : "false"}">
            <img class="ep-thumb" src="${escapeHtml(cover)}" alt="" loading="lazy" />
            <div class="ep-item-body">
              <div class="ep-item-show">${escapeHtml(ep.podcast_title)}</div>
              <div class="ep-item-title">${escapeHtml(ep.title)}</div>
              <div class="ep-item-badges">
                <span class="mini-pill">${escapeHtml(ep.duration_formatted || "00:00")}</span>
                ${langBadge}
                ${demoBadge}
              </div>
            </div>
          </button>
        `;
      })
      .join("");

    els.episodeList.querySelectorAll(".episode-item").forEach((btn) => {
      btn.addEventListener("click", () => {
        const id = btn.getAttribute("data-episode-id");
        if (id) {
          selectEpisode(id);
          els.sidebar.classList.remove("is-open");
        }
      });
    });
  }

  // --------------------------------------------------------------------------
  // Main Editorial Reader Rendering (7 Podwise Sections)
  // --------------------------------------------------------------------------

  function buildBilingualBlock(enText, zhText, { extraClass = "" } = {}) {
    const parts = [];
    if (enText) {
      parts.push(`<div class="en-only ${extraClass}">${escapeHtml(enText)}</div>`);
    }
    if (zhText) {
      parts.push(`<div class="zh-block zh-only">${escapeHtml(zhText)}</div>`);
    }
    return parts.join("");
  }

  function renderSummarySection(notes) {
    const text = notes.summary?.text || "";
    const zh = notes.summary?.translation || "";
    if (!text && !zh) return "";
    const enParas = text.split(/\n\s*\n+/).map((p) => p.trim()).filter(Boolean);
    const zhParas = zh ? zh.split(/\n\s*\n+/).map((p) => p.trim()).filter(Boolean) : [];
    const maxLen = Math.max(enParas.length, zhParas.length);
    let pairsHtml = "";
    for (let i = 0; i < maxLen; i++) {
      const enP = enParas[i] || "";
      const zhP = zhParas[i] || "";
      pairsHtml += `
        <div class="summary-pair">
          ${enP ? `<p class="summary-en en-only">${escapeHtml(enP)}</p>` : ""}
          ${zhP ? `<div class="zh-block zh-only">${escapeHtml(zhP)}</div>` : ""}
        </div>
      `;
    }
    return `
      <section class="pod-section" id="sec-summary">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">✦</span>
            <span>Summary</span>
          </h2>
        </div>
        <div class="summary-card">${pairsHtml}</div>
      </section>
    `;
  }

  function renderTakeawaysSection(notes) {
    const items = notes.takeaways || [];
    if (!items.length) return "";
    const cards = items
      .map((item, i) => {
        const num = String(i + 1).padStart(2, "0");
        return `
          <div class="takeaway-card">
            <span class="takeaway-idx">${num}</span>
            <div class="takeaway-body">
              <div class="takeaway-text en-only">${escapeHtml(item.text)}</div>
              ${item.translation ? `<div class="zh-block zh-only">${escapeHtml(item.translation)}</div>` : ""}
            </div>
          </div>
        `;
      })
      .join("");
    return `
      <section class="pod-section" id="sec-takeaways">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">⚡</span>
            <span>Takeaways</span>
          </h2>
        </div>
        <div class="takeaway-list">${cards}</div>
      </section>
    `;
  }

  function renderQasSection(notes) {
    const items = notes.qas || [];
    if (!items.length) return "";
    const cards = items
      .map((qa) => {
        const tsBtn =
          qa.timestamp && qa.start !== null && qa.start !== undefined
            ? `<button class="ts-pill" type="button" data-seek="${escapeHtml(qa.start)}">▶ ${escapeHtml(qa.timestamp)}</button>`
            : "";
        return `
          <div class="qa-card">
            <div class="qa-q-header">
              <div style="flex:1;min-width:0">
                <div class="qa-question en-only"><span class="qa-q-badge">Q</span>${escapeHtml(qa.question)}</div>
                ${qa.question_zh ? `<div class="zh-block zh-only"><strong>Q:</strong> ${escapeHtml(qa.question_zh)}</div>` : ""}
              </div>
              ${tsBtn}
            </div>
            <div class="qa-answer-box">
              <div class="en-only">${escapeHtml(qa.answer)}</div>
              ${qa.answer_zh ? `<div class="zh-block zh-only">${escapeHtml(qa.answer_zh)}</div>` : ""}
            </div>
          </div>
        `;
      })
      .join("");
    return `
      <section class="pod-section" id="sec-qas">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">?</span>
            <span>Q&amp;A</span>
          </h2>
        </div>
        <div class="qa-list">${cards}</div>
      </section>
    `;
  }

  function renderKeywordsSection(notes) {
    const items = notes.keywords || [];
    if (!items.length) return "";
    const cards = items
      .map((kw) => {
        return `
          <div class="keyword-card">
            <div class="kw-head">
              <span class="kw-term">${escapeHtml(kw.term)}</span>
              ${kw.category ? `<span class="kw-cat">${escapeHtml(kw.category)}</span>` : ""}
            </div>
            ${kw.term_zh ? `<span class="kw-term-zh zh-only">${escapeHtml(kw.term_zh)}</span>` : ""}
            <div class="kw-desc en-only">${escapeHtml(kw.description)}</div>
            ${kw.description_zh ? `<div class="zh-block zh-only">${escapeHtml(kw.description_zh)}</div>` : ""}
          </div>
        `;
      })
      .join("");
    return `
      <section class="pod-section" id="sec-keywords">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">#</span>
            <span>Keywords</span>
          </h2>
        </div>
        <div class="keywords-grid">${cards}</div>
      </section>
    `;
  }

  function renderHighlightsSection(notes) {
    const items = notes.highlights || [];
    if (!items.length) return "";
    const cards = items
      .map((hl) => {
        return `
          <div class="highlight-card">
            <div class="highlight-meta">
              <button class="ts-pill" type="button" data-seek="${escapeHtml(hl.start || 0)}" title="Jump audio to ${escapeHtml(hl.time)}">
                ▶ ${escapeHtml(hl.time || formatTime(hl.start || 0))}
              </button>
              <button class="qc-pill" type="button" data-qc-speaker="${escapeHtml(hl.speaker || "Speaker")}" data-qc-time="${escapeHtml(hl.time || formatTime(hl.start || 0))}" data-qc-text="${escapeHtml(hl.text || "")}" data-qc-zh="${escapeHtml(hl.translation || "")}" title="Generate shareable quote card">
                ✦ Quote Card
              </button>
              ${hl.speaker ? `<span class="highlight-speaker">${escapeHtml(hl.speaker)}</span>` : ""}
            </div>
            <div class="highlight-quote en-only">“${escapeHtml(hl.text)}”</div>
            ${hl.translation ? `<div class="zh-block zh-only">「${escapeHtml(hl.translation)}」</div>` : ""}
          </div>
        `;
      })
      .join("");
    return `
      <section class="pod-section" id="sec-highlights">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">💡</span>
            <span>Highlights</span>
          </h2>
        </div>
        <div class="highlights-list">${cards}</div>
      </section>
    `;
  }

  function renderMindmapSection(notes) {
    const parts = notes.mindmap || [];
    if (!parts.length) return "";
    const chevronSvg = `<svg class="mm-chevron" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><polyline points="9 18 15 12 9 6"></polyline></svg>`;

    const partsHtml = parts
      .map((part) => {
        const chHtml = (part.chapters || [])
          .map((ch) => {
            const bullets = (ch.bullets || [])
              .map(
                (b) => `
                  <li>
                    <span class="en-only">${escapeHtml(b.text)}</span>
                    ${b.translation ? `<span class="mm-bullet-zh zh-only">${escapeHtml(b.translation)}</span>` : ""}
                  </li>
                `
              )
              .join("");
            return `
              <details class="mm-chapter" open>
                <summary>
                  ${chevronSvg}
                  <div>
                    <div class="en-only">${escapeHtml(ch.title)}</div>
                    ${ch.title_zh ? `<div class="zh-inline zh-only">${escapeHtml(ch.title_zh)}</div>` : ""}
                  </div>
                </summary>
                <ul class="mm-bullets">${bullets}</ul>
              </details>
            `;
          })
          .join("");

        return `
          <details class="mm-part" open>
            <summary>
              ${chevronSvg}
              <div>
                <div class="en-only">${escapeHtml(part.title)}</div>
                ${part.title_zh ? `<div class="zh-inline zh-only">${escapeHtml(part.title_zh)}</div>` : ""}
              </div>
            </summary>
            <div class="mm-part-body">${chHtml}</div>
          </details>
        `;
      })
      .join("");

    return `
      <section class="pod-section" id="sec-mindmap">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">◈</span>
            <span>Mindmap</span>
          </h2>
          <div class="mindmap-controls">
            <button class="btn-secondary" id="mm-expand-all" type="button">Expand All</button>
            <button class="btn-secondary" id="mm-collapse-all" type="button">Collapse All</button>
          </div>
        </div>
        <div class="mindmap-tree" id="mindmap-tree">${partsHtml}</div>
      </section>
    `;
  }

  function renderTranscriptChaptersHtml(notes) {
    const chapters = notes.chapters || [];
    const spFilter = state.speakerFilter;
    const q = state.transcriptQuery.trim().toLowerCase();
    let globalTurnIdx = 0;
    let visibleTurns = 0;
    const parts = [];

    for (const ch of chapters) {
      const turnCards = [];
      for (const turn of ch.turns || []) {
        const curIdx = globalTurnIdx++;
        const matchSpeaker = spFilter === "ALL" || turn.speaker === spFilter;
        const matchQuery =
          !q ||
          (turn.text || "").toLowerCase().includes(q) ||
          (turn.translation || "").toLowerCase().includes(q) ||
          (turn.speaker || "").toLowerCase().includes(q);
        if (!matchSpeaker || !matchQuery) continue;
        visibleTurns++;

        const isPlaying = curIdx === state.activeTurnIndex ? "is-playing" : "";
        const color = speakerColor(turn.speaker);
        const textHtml = q ? highlightMatch(turn.text, state.transcriptQuery) : escapeHtml(turn.text);
        const zhHtml = turn.translation
          ? q
            ? highlightMatch(turn.translation, state.transcriptQuery)
            : escapeHtml(turn.translation)
          : "";

        turnCards.push(`
          <div class="turn-card ${isPlaying}" data-turn-index="${curIdx}" data-start="${escapeHtml(turn.start || 0)}">
            <div class="turn-header">
              <span class="turn-speaker">
                <span class="speaker-avatar" style="background:${color}">${escapeHtml(speakerInitial(turn.speaker))}</span>
                <span>${escapeHtml(turn.speaker)}</span>
              </span>
              <span style="display:inline-flex;align-items:center;gap:6px;">
                <button class="qc-pill" type="button" data-qc-speaker="${escapeHtml(turn.speaker || "Speaker")}" data-qc-time="${escapeHtml(turn.time || formatTime(turn.start || 0))}" data-qc-text="${escapeHtml(turn.text || "")}" data-qc-zh="${escapeHtml(turn.translation || "")}" title="Generate shareable quote card">
                  ✦ Quote Card
                </button>
                <button class="ts-pill" type="button" data-seek="${escapeHtml(turn.start || 0)}" data-turn-index="${curIdx}">
                  ▶ ${escapeHtml(turn.time || formatTime(turn.start || 0))}
                </button>
              </span>
            </div>
            <div class="turn-text en-only">${textHtml}</div>
            ${zhHtml ? `<div class="zh-block zh-only">${zhHtml}</div>` : ""}
          </div>
        `);
      }

      if (!turnCards.length && (spFilter !== "ALL" || q)) continue;

      parts.push(`
        <div class="chapter-block">
          <div class="chapter-header-card">
            <div class="chapter-title-row">
              <h3 class="chapter-title en-only">${escapeHtml(ch.title)}</h3>
              <button class="ts-pill" type="button" data-seek="${escapeHtml(ch.start || 0)}">
                ▶ ${escapeHtml(ch.time || formatTime(ch.start || 0))}
              </button>
            </div>
            ${ch.title_zh ? `<div class="zh-inline zh-only">${escapeHtml(ch.title_zh)}</div>` : ""}
            ${ch.summary ? `<p class="chapter-summary en-only">${escapeHtml(ch.summary)}</p>` : ""}
            ${ch.summary_zh ? `<div class="zh-block zh-only">${escapeHtml(ch.summary_zh)}</div>` : ""}
          </div>
          <div class="turns-list">${turnCards.join("")}</div>
        </div>
      `);
    }

    if (!visibleTurns) {
      return `<div class="empty-state">No transcript turns match your current filter.</div>`;
    }
    return parts.join("");
  }

  function renderTranscriptSection(notes) {
    const chapters = notes.chapters || [];
    const totalTurns = chapters.reduce((acc, c) => acc + (c.turns?.length || 0), 0);
    if (!totalTurns) return "";

    const speakers = notes.speakers || [];
    const speakerPills = [
      `<button class="filter-pill ${state.speakerFilter === "ALL" ? "is-active" : ""}" type="button" data-speaker="ALL">All Speakers</button>`,
      ...speakers.map(
        (sp) =>
          `<button class="filter-pill ${state.speakerFilter === sp ? "is-active" : ""}" type="button" data-speaker="${escapeHtml(sp)}">${escapeHtml(sp)}</button>`
      ),
    ].join("");

    return `
      <section class="pod-section" id="sec-transcript">
        <div class="section-header">
          <h2 class="section-title">
            <span class="section-icon" aria-hidden="true">¶</span>
            <span>Transcript</span>
          </h2>
        </div>
        <div class="transcript-toolbar">
          <div class="speaker-filter-row" id="speaker-filter-row">${speakerPills}</div>
          <input
            type="search"
            class="transcript-search-input"
            id="transcript-search-input"
            placeholder="Filter transcript…"
            value="${escapeHtml(state.transcriptQuery)}"
            aria-label="Filter transcript turns"
          />
        </div>
        <div id="transcript-body">${renderTranscriptChaptersHtml(notes)}</div>
      </section>
    `;
  }

  function renderReader(episode) {
    const meta = episode.metadata || {};
    const epInfo = meta.episode || {};
    const podInfo = meta.podcast || {};
    const notes = episode.notes || {};
    const isBilingual = Boolean(notes.is_bilingual);

    if (!isBilingual) {
      state.langMode = "en";
    } else if (!["bilingual", "en", "zh"].includes(state.langMode)) {
      state.langMode = "bilingual";
    }
    els.readerContainer.setAttribute("data-lang-mode", isBilingual ? state.langMode : "en");

    const title = epInfo.title || meta.title || episode.episode_id;
    const showName = podInfo.title || meta.podcast_title || "Local Podcast";
    const cover = safeUrl(epInfo.cover_url || podInfo.cover_url || "");
    const platform = PLATFORM_LABELS[meta.source_platform] || meta.source_platform || "Local";
    const pubDate = (epInfo.pub_date_cst || epInfo.pub_date_utc || "").slice(0, 10);
    const durFmt = epInfo.duration_formatted || formatTime(epInfo.duration_seconds || 0);

    els.topbarBreadcrumb.textContent = `${showName}  /  ${title}`;

    const speakersHtml = (notes.speakers || [])
      .map(
        (sp) => `
          <span class="speaker-pill">
            <span class="speaker-avatar" style="background:${speakerColor(sp)}">${escapeHtml(speakerInitial(sp))}</span>
            <span>${escapeHtml(sp)}</span>
          </span>
        `
      )
      .join("");

    const origLangCode = (meta.language && meta.language.primary) || "en";
    const origLangMeta = getLangMeta(origLangCode);
    const targetLangCode = notes.target_language || "zh";
    const targetLangMeta = getLangMeta(targetLangCode);
    const origLabel = origLangMeta.short === targetLangMeta.short ? "Original" : origLangMeta.short;

    const langToggleHtml = isBilingual
      ? `
        <div class="segmented-control" id="lang-toggle" role="group" aria-label="Language display mode">
          <button class="seg-btn ${state.langMode === "bilingual" ? "is-active" : ""}" type="button" data-lang="bilingual">
            <span class="purple-dot"></span>Bilingual
          </button>
          <button class="seg-btn ${state.langMode === "en" ? "is-active" : ""}" type="button" data-lang="en">${escapeHtml(origLabel)}</button>
          <button class="seg-btn ${state.langMode === "zh" ? "is-active" : ""}" type="button" data-lang="zh">${escapeHtml(targetLangMeta.native)}</button>
        </div>
      `
      : `<span class="platform-badge">Single-Language Notes</span>`;

    const totalTurns = (notes.chapters || []).reduce((acc, c) => acc + (c.turns?.length || 0), 0);
    const navItems = [
      notes.summary?.text ? { id: "sec-summary", label: "Summary" } : null,
      notes.takeaways?.length ? { id: "sec-takeaways", label: "Takeaways", count: notes.takeaways.length } : null,
      notes.qas?.length ? { id: "sec-qas", label: "Q&A", count: notes.qas.length } : null,
      notes.keywords?.length ? { id: "sec-keywords", label: "Keywords", count: notes.keywords.length } : null,
      notes.highlights?.length ? { id: "sec-highlights", label: "Highlights", count: notes.highlights.length } : null,
      notes.mindmap?.length ? { id: "sec-mindmap", label: "Mindmap" } : null,
      totalTurns ? { id: "sec-transcript", label: "Transcript", count: totalTurns } : null,
    ].filter(Boolean);

    const navHtml = navItems
      .map(
        (item, idx) => `
          <button class="nav-tab ${idx === 0 ? "is-active" : ""}" type="button" data-target="${item.id}">
            <span>${item.label}</span>
            ${item.count !== undefined ? `<span class="tab-count">${item.count}</span>` : ""}
          </button>
        `
      )
      .join("");

    const sectionsHtml = [
      renderSummarySection(notes),
      renderTakeawaysSection(notes),
      renderQasSection(notes),
      renderKeywordsSection(notes),
      renderHighlightsSection(notes),
      renderMindmapSection(notes),
      renderTranscriptSection(notes),
    ].join("");

    els.readerContainer.innerHTML = `
      <header class="episode-hero">
        <img class="hero-cover" src="${escapeHtml(cover)}" alt="" />
        <div class="hero-info">
          <div class="hero-meta-row">
            <span class="show-name-tag">${escapeHtml(showName)}</span>
            <span class="meta-dot">·</span>
            <span class="platform-badge">${escapeHtml(platform)}</span>
            <span class="meta-dot">·</span>
            <span>${escapeHtml(durFmt)}</span>
            ${pubDate ? `<span class="meta-dot">·</span><span>${escapeHtml(pubDate)}</span>` : ""}
          </div>
          <h1 class="hero-title">${escapeHtml(title)}</h1>
          ${speakersHtml ? `<div class="hero-speakers">${speakersHtml}</div>` : ""}
        </div>
      </header>

      <div class="hero-toolbar">
        ${langToggleHtml}
        <div class="toolbar-right">
          <button class="btn-secondary" id="hero-ask-btn" type="button" title="Chat with this episode (⌘J)">
            <span style="color:var(--accent)">✦</span>
            <span>Ask AI</span>
          </button>
          <button class="btn-secondary" id="copy-md-btn" type="button" title="Copy Obsidian Markdown to clipboard">
            <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <rect x="9" y="9" width="13" height="13" rx="2" ry="2"></rect>
              <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"></path>
            </svg>
            <span>Copy MD</span>
          </button>
          <div class="dropdown" id="export-dropdown">
            <button class="btn-secondary" id="export-menu-btn" type="button" aria-haspopup="true" aria-expanded="false">
              <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"></path>
                <polyline points="7 10 12 15 17 10"></polyline>
                <line x1="12" y1="15" x2="12" y2="3"></line>
              </svg>
              <span>Export</span>
              <span style="opacity:0.6;font-size:10px">▾</span>
            </button>
            <div class="dropdown-menu hidden" id="export-menu" role="menu">
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "obsidian"))}" download>
                <span>Obsidian Vault</span><span class="ext-tag">.md</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "notion"))}" download>
                <span>Notion Markdown</span><span class="ext-tag">.md</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "logseq"))}" download>
                <span>Logseq Outliner</span><span class="ext-tag">.md</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "tana"))}" download>
                <span>Tana Paste</span><span class="ext-tag">.txt</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "markdown"))}" download>
                <span>Clean Markdown (Bear / Apple Notes)</span><span class="ext-tag">.md</span>
              </a>
              <div class="dropdown-divider"></div>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "anki"))}" download>
                <span>Anki Flashcards</span><span class="ext-tag">.tsv</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "readwise-csv"))}" download>
                <span>Readwise Highlights</span><span class="ext-tag">.csv</span>
              </a>
              <div class="dropdown-divider"></div>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "srt"))}" download>
                <span>SubRip Subtitles</span><span class="ext-tag">.srt</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "vtt"))}" download>
                <span>WebVTT Subtitles</span><span class="ext-tag">.vtt</span>
              </a>
              <div class="dropdown-divider"></div>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "html"))}" download>
                <span>Standalone Reader</span><span class="ext-tag">.html</span>
              </a>
              <a class="dropdown-item" href="${escapeHtml(getExportUrl(episode, "json"))}" download>
                <span>Structured Notes</span><span class="ext-tag">.json</span>
              </a>
            </div>
          </div>
        </div>
      </div>

      ${navHtml ? `<nav class="section-nav" id="section-nav" aria-label="Episode sections">${navHtml}</nav>` : ""}

      <div class="sections-body">
        ${sectionsHtml || `<div class="empty-state">Episode ingested — run local transcription to populate interactive notes &amp; transcript.</div>`}
      </div>
    `;

    bindReaderEvents(episode);
  }

  function bindReaderEvents(episode) {
    // Language mode toggle
    const langToggle = $("lang-toggle");
    if (langToggle) {
      langToggle.querySelectorAll(".seg-btn").forEach((btn) => {
        btn.addEventListener("click", () => {
          state.langMode = btn.getAttribute("data-lang") || "bilingual";
          els.readerContainer.setAttribute("data-lang-mode", state.langMode);
          langToggle.querySelectorAll(".seg-btn").forEach((b) => b.classList.remove("is-active"));
          btn.classList.add("is-active");
        });
      });
    }

    // Hero Ask AI button
    const heroAskBtn = $("hero-ask-btn");
    if (heroAskBtn) {
      heroAskBtn.addEventListener("click", () => {
        openAskDrawer();
      });
    }

    // Export menu toggle
    const exportBtn = $("export-menu-btn");
    const exportMenu = $("export-menu");
    if (exportBtn && exportMenu) {
      exportBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        const isOpen = !exportMenu.classList.contains("hidden");
        exportMenu.classList.toggle("hidden", isOpen);
        exportBtn.setAttribute("aria-expanded", String(!isOpen));
      });
    }

    // Copy Markdown
    const copyBtn = $("copy-md-btn");
    if (copyBtn) {
      copyBtn.addEventListener("click", async () => {
        try {
          const resp = await fetch(getExportUrl(episode, "obsidian", true));
          const md = await resp.text();
          await navigator.clipboard.writeText(md);
          showToast("Copied Obsidian Markdown to clipboard");
        } catch (_) {
          showToast("Export ready via Export menu");
        }
      });
    }

    // Sticky Section Nav click -> smooth scroll
    const secNav = $("section-nav");
    if (secNav) {
      secNav.querySelectorAll(".nav-tab").forEach((tab) => {
        tab.addEventListener("click", () => {
          const targetId = tab.getAttribute("data-target");
          const targetEl = targetId ? $(targetId) : null;
          if (targetEl) {
            targetEl.scrollIntoView({ behavior: "smooth", block: "start" });
            secNav.querySelectorAll(".nav-tab").forEach((t) => t.classList.remove("is-active"));
            tab.classList.add("is-active");
          }
        });
      });
    }

    // Mindmap Expand / Collapse All
    const expandBtn = $("mm-expand-all");
    const collapseBtn = $("mm-collapse-all");
    const mmTree = $("mindmap-tree");
    if (expandBtn && mmTree) {
      expandBtn.addEventListener("click", () => {
        mmTree.querySelectorAll("details").forEach((d) => (d.open = true));
      });
    }
    if (collapseBtn && mmTree) {
      collapseBtn.addEventListener("click", () => {
        mmTree.querySelectorAll("details").forEach((d) => (d.open = false));
      });
    }

    // Transcript Speaker Filter & Search
    const spRow = $("speaker-filter-row");
    const trInput = $("transcript-search-input");
    const rerenderTranscript = () => {
      const body = $("transcript-body");
      if (body && state.activeEpisode) {
        body.innerHTML = renderTranscriptChaptersHtml(state.activeEpisode.notes);
        bindSeekButtons(body);
        bindQuoteCardButtons(body);
      }
    };
    if (spRow) {
      spRow.querySelectorAll(".filter-pill").forEach((pill) => {
        pill.addEventListener("click", () => {
          state.speakerFilter = pill.getAttribute("data-speaker") || "ALL";
          spRow.querySelectorAll(".filter-pill").forEach((p) => p.classList.remove("is-active"));
          pill.classList.add("is-active");
          rerenderTranscript();
        });
      });
    }
    if (trInput) {
      trInput.addEventListener("input", () => {
        state.transcriptQuery = trInput.value;
        rerenderTranscript();
      });
    }

    // Click-to-seek on every timestamp pill & Quote Card trigger
    bindSeekButtons(els.readerContainer);
    bindQuoteCardButtons(els.readerContainer);
  }

  let activeQuotePayload = null;

  function wrapQuoteCanvasLines(ctx, text, maxWidth) {
    const lines = [];
    const paragraphs = String(text || "").split(/\n+/);
    paragraphs.forEach((para) => {
      const hasSpaces = /\s/.test(para) && !/[\u4e00-\u9fff]/.test(para.slice(0, 16));
      const units = hasSpaces ? para.split(/(\s+)/) : Array.from(para);
      let cur = "";
      units.forEach((u) => {
        const cand = cur + u;
        if (cur && ctx.measureText(cand).width > maxWidth) {
          lines.push(cur.trimEnd());
          cur = u.trimStart();
        } else {
          cur = cand;
        }
      });
      if (cur.trim()) lines.push(cur.trimEnd());
    });
    return lines;
  }

  function openQuoteCardModal(payload) {
    activeQuotePayload = payload;
    const backdrop = $("quote-card-modal-backdrop");
    const canvas = $("quote-card-canvas");
    const titleEl = $("quote-card-modal-title");
    const subEl = $("quote-card-modal-sub");
    if (!backdrop || !canvas) return;

    const hasTrans = Boolean(payload.zh && payload.zh.trim());
    if (titleEl) {
      titleEl.textContent = hasTrans ? "Shareable Bilingual Quote Card" : "Shareable Quote Card";
    }
    if (subEl) {
      subEl.textContent = hasTrans
        ? "2× Retina bilingual PNG card & timestamped Markdown quote"
        : "2× Retina PNG card & timestamped Markdown quote (monolingual segment)";
    }

    const ctx = canvas.getContext("2d");
    const W = 1080;
    const pad = 76;
    const innerW = W - pad * 2;
    const meta = (state.activeEpisode && state.activeEpisode.metadata) || {};
    const podTitle = (meta.podcast && meta.podcast.title) || "PodLocal";
    const epTitle = (meta.episode && meta.episode.title) || "";

    ctx.font = '500 34px Inter, "PingFang SC", sans-serif';
    const origLines = wrapQuoteCanvasLines(ctx, payload.text, innerW).slice(0, 10);
    ctx.font = '400 30px Inter, "PingFang SC", sans-serif';
    const zhLines = hasTrans ? wrapQuoteCanvasLines(ctx, payload.zh, innerW - 36).slice(0, 9) : [];
    ctx.font = '600 26px Inter, "PingFang SC", sans-serif';
    const titleLines = wrapQuoteCanvasLines(ctx, epTitle, innerW).slice(0, 2);

    const origH = origLines.length * 50;
    const zhH = zhLines.length ? zhLines.length * 44 + 44 : 0;
    const titleH = titleLines.length * 36;
    const H = Math.max(680, 170 + origH + (zhH ? zhH + 28 : 0) + 110 + titleH);
    canvas.width = W;
    canvas.height = H;

    const grad = ctx.createLinearGradient(0, 0, W, H);
    grad.addColorStop(0, "#07111c");
    grad.addColorStop(1, "#0e2236");
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, W, H);

    ctx.strokeStyle = "rgba(232, 184, 102, 0.35)";
    ctx.lineWidth = 3;
    ctx.strokeRect(24, 24, W - 48, H - 48);

    let y = 88;
    ctx.fillStyle = "#e8b866";
    ctx.font = '700 25px Inter, "PingFang SC", sans-serif';
    ctx.fillText(`${payload.speaker}  ·  [${payload.time}]`, pad, y);

    y += 58;
    ctx.fillStyle = "#f5f3ee";
    ctx.font = '500 34px Inter, "PingFang SC", sans-serif';
    origLines.forEach((ln) => {
      ctx.fillText(ln, pad, y);
      y += 50;
    });

    if (zhLines.length) {
      y += 14;
      ctx.fillStyle = "rgba(139, 92, 246, 0.14)";
      ctx.fillRect(pad, y - 30, innerW, zhH);
      ctx.fillStyle = "#a78bfa";
      ctx.fillRect(pad, y - 30, 5, zhH);
      ctx.fillStyle = "#dfd5ff";
      ctx.font = '400 30px Inter, "PingFang SC", sans-serif';
      let zy = y + 10;
      zhLines.forEach((ln) => {
        ctx.fillText(ln, pad + 24, zy);
        zy += 44;
      });
    }

    y = H - 88 - titleH;
    ctx.strokeStyle = "rgba(218, 234, 248, 0.14)";
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(pad, y);
    ctx.lineTo(W - pad, y);
    ctx.stroke();

    y += 40;
    ctx.fillStyle = "#f5f3ee";
    ctx.font = '600 26px Inter, "PingFang SC", sans-serif';
    titleLines.forEach((ln) => {
      ctx.fillText(ln, pad, y);
      y += 36;
    });

    ctx.fillStyle = "#a9bccd";
    ctx.font = '500 22px Inter, "PingFang SC", sans-serif';
    ctx.fillText(`${podTitle}  ·  PodLocal`, pad, y + 8);

    backdrop.classList.remove("hidden");
  }

  function bindQuoteCardButtons(root) {
    root.querySelectorAll("[data-qc-text]").forEach((btn) => {
      btn.addEventListener("click", (e) => {
        e.stopPropagation();
        openQuoteCardModal({
          speaker: btn.getAttribute("data-qc-speaker") || "Speaker",
          time: btn.getAttribute("data-qc-time") || "00:00",
          text: btn.getAttribute("data-qc-text") || "",
          zh: btn.getAttribute("data-qc-zh") || "",
        });
      });
    });
  }

  function setupQuoteCardModal() {
    const backdrop = $("quote-card-modal-backdrop");
    const closeBtn = $("close-quote-card-btn");
    const dlBtn = $("download-quote-png-btn");
    const copyBtn = $("copy-quote-md-btn");
    if (!backdrop) return;

    const closeModal = () => backdrop.classList.add("hidden");
    if (closeBtn) closeBtn.addEventListener("click", closeModal);
    backdrop.addEventListener("click", (e) => {
      if (e.target === backdrop) closeModal();
    });
    if (dlBtn) {
      dlBtn.addEventListener("click", () => {
        const canvas = $("quote-card-canvas");
        if (!canvas || !activeQuotePayload) return;
        canvas.toBlob((blob) => {
          if (!blob) return;
          const url = URL.createObjectURL(blob);
          const a = document.createElement("a");
          a.href = url;
          a.download = `podlocal-quote-${String(activeQuotePayload.time).replace(/:/g, "-")}.png`;
          document.body.appendChild(a);
          a.click();
          a.remove();
          setTimeout(() => URL.revokeObjectURL(url), 1000);
        }, "image/png");
      });
    }
    if (copyBtn) {
      copyBtn.addEventListener("click", async () => {
        if (!activeQuotePayload) return;
        const meta = (state.activeEpisode && state.activeEpisode.metadata) || {};
        const podTitle = (meta.podcast && meta.podcast.title) || "Podcast";
        const epTitle = (meta.episode && meta.episode.title) || "";
        const lines = [
          `> **[${activeQuotePayload.time}] ${activeQuotePayload.speaker}:** ${activeQuotePayload.text}`,
          ...(activeQuotePayload.zh ? [`> ${activeQuotePayload.zh}`] : []),
          `> — *${epTitle}* (${podTitle})`,
        ];
        try {
          await navigator.clipboard.writeText(lines.join("\n"));
          showToast("Copied Markdown quote to clipboard");
        } catch (_) {}
      });
    }
  }

  function bindSeekButtons(root) {
    root.querySelectorAll("[data-seek]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const sec = parseFloat(btn.getAttribute("data-seek") || "0");
        const turnIdxAttr = btn.getAttribute("data-turn-index");
        const targetEpId = btn.getAttribute("data-episode-id");
        if (targetEpId && targetEpId !== state.activeEpisodeId) {
          await selectEpisode(targetEpId, { jumpSeconds: sec });
          seekToEpisodeTime(sec, { autoplay: true });
          return;
        }
        seekToEpisodeTime(sec, {
          autoplay: true,
          explicitTurnIndex: turnIdxAttr !== null ? parseInt(turnIdxAttr, 10) : null,
        });
      });
    });
  }

  // --------------------------------------------------------------------------
  // Audio Player & Live Transcript Sync
  // --------------------------------------------------------------------------

  function getFlatTurns(episode) {
    const out = [];
    for (const ch of episode?.notes?.chapters || []) {
      for (const t of ch.turns || []) {
        out.push(t);
      }
    }
    return out;
  }

  function getEpisodeLogicalDuration(episode) {
    const metaDur = Number(episode?.metadata?.episode?.duration_seconds || 0);
    const audioDur = Number.isFinite(els.audioEl.duration) ? els.audioEl.duration : 0;
    return metaDur > 0 ? metaDur : audioDur;
  }

  function updateSeekVisual(curSec, dur) {
    const pct = dur > 0 ? Math.max(0, Math.min(100, (curSec / dur) * 100)) : 0;
    els.playerSeek.style.setProperty("--seek-pct", `${pct.toFixed(2)}%`);
  }

  function loadAudioForEpisode(episode) {
    els.audioEl.pause();
    els.playerDock.classList.remove("is-playing");
    state.activeTurnIndex = -1;
    state.logicalTime = 0;

    if (!episode.has_audio || !episode.audio_url) {
      els.playerDock.classList.add("hidden");
      return;
    }

    const meta = episode.metadata || {};
    const epInfo = meta.episode || {};
    const podInfo = meta.podcast || {};
    const cover = safeUrl(epInfo.cover_url || podInfo.cover_url || "");

    els.playerCover.src = cover;
    els.playerTitle.textContent = epInfo.title || episode.episode_id;
    els.audioEl.src = episode.audio_url;
    els.audioEl.playbackRate = SPEED_STEPS[state.speedIndex];

    const dur = getEpisodeLogicalDuration(episode);
    els.playerSeek.max = String(Math.max(1, Math.floor(dur)));
    els.playerSeek.value = "0";
    updateSeekVisual(0, dur);
    els.playerTimeCurrent.textContent = "00:00";
    els.playerTimeTotal.textContent = formatTime(dur);
    els.demoAudioNote.classList.toggle("hidden", !episode.is_demo);
    els.playerDock.classList.remove("hidden");

    updateActiveChapterAndTurn(0, { scrollIntoView: false });
    updateMediaSession(episode);
  }

  function updateMediaSession(episode) {
    if (!("mediaSession" in navigator) || !episode) return;
    try {
      const meta = episode.metadata || {};
      const epInfo = meta.episode || {};
      const podInfo = meta.podcast || {};
      const artworkUrl = safeUrl(epInfo.cover_url || podInfo.cover_url || "");
      const artwork = artworkUrl ? [{ src: artworkUrl, sizes: "512x512" }] : [];
      navigator.mediaSession.metadata = new MediaMetadata({
        title: epInfo.title || episode.episode_id || "PodLocal",
        artist: podInfo.title || "PodLocal",
        album: "PodLocal",
        artwork,
      });
      navigator.mediaSession.setActionHandler("play", () => {
        els.audioEl.play().catch(() => {});
      });
      navigator.mediaSession.setActionHandler("pause", () => {
        els.audioEl.pause();
      });
      navigator.mediaSession.setActionHandler("seekbackward", (details) => {
        const offset = (details && details.seekOffset) || 15;
        seekToEpisodeTime(state.logicalTime - offset, { autoplay: !els.audioEl.paused });
      });
      navigator.mediaSession.setActionHandler("seekforward", (details) => {
        const offset = (details && details.seekOffset) || 15;
        seekToEpisodeTime(state.logicalTime + offset, { autoplay: !els.audioEl.paused });
      });
      navigator.mediaSession.setActionHandler("seekto", (details) => {
        if (details && typeof details.seekTime === "number") {
          seekToEpisodeTime(details.seekTime, { autoplay: !els.audioEl.paused });
        }
      });
    } catch (_) {}
  }

  function seekToEpisodeTime(targetSeconds, { autoplay = true, explicitTurnIndex = null, scrollIntoView = true } = {}) {
    if (!state.activeEpisode || !state.activeEpisode.has_audio) return;
    const dur = getEpisodeLogicalDuration(state.activeEpisode);
    const clamped = Math.max(0, Math.min(dur || targetSeconds, targetSeconds));
    state.logicalTime = clamped;

    const audioDur = Number.isFinite(els.audioEl.duration) ? els.audioEl.duration : 0;
    if (audioDur > 0) {
      if (state.activeEpisode.is_demo && dur > audioDur + 5) {
        // Proportionally map full episode timeline onto compact demo chime audio
        els.audioEl.currentTime = Math.min(audioDur - 0.1, (clamped / dur) * audioDur);
      } else {
        els.audioEl.currentTime = Math.min(audioDur - 0.1, clamped);
      }
    }

    els.playerSeek.value = String(Math.floor(clamped));
    updateSeekVisual(clamped, dur);
    els.playerTimeCurrent.textContent = formatTime(clamped);
    updateActiveChapterAndTurn(clamped, {
      scrollIntoView,
      explicitTurnIndex,
    });

    if (autoplay) {
      els.audioEl.play().catch(() => {});
    }
  }

  function updateActiveChapterAndTurn(seconds, { scrollIntoView = false, explicitTurnIndex = null } = {}) {
    if (!state.activeEpisode) return;
    const notes = state.activeEpisode.notes || {};
    const chapters = notes.chapters || [];

    // Active chapter label in dock
    let activeChapter = chapters[0] || null;
    for (const ch of chapters) {
      if (seconds >= Number(ch.start || 0) - 0.5) {
        activeChapter = ch;
      }
    }
    if (activeChapter) {
      els.playerChapterText.textContent = activeChapter.title || "Playing";
    }

    // Active turn highlight
    const turns = getFlatTurns(state.activeEpisode);
    let nextIdx = explicitTurnIndex;
    if (nextIdx === null || nextIdx === undefined) {
      nextIdx = -1;
      for (let i = 0; i < turns.length; i++) {
        if (seconds >= Number(turns[i].start || 0) - 0.5) {
          nextIdx = i;
        } else {
          break;
        }
      }
    }

    if (nextIdx !== state.activeTurnIndex) {
      const prevEl = els.readerContainer.querySelector(`.turn-card.is-playing`);
      if (prevEl) prevEl.classList.remove("is-playing");
      state.activeTurnIndex = nextIdx;
      if (nextIdx >= 0) {
        const nextEl = els.readerContainer.querySelector(`.turn-card[data-turn-index="${nextIdx}"]`);
        if (nextEl) {
          nextEl.classList.add("is-playing");
          if (scrollIntoView) {
            nextEl.scrollIntoView({ behavior: "smooth", block: "center" });
          }
        }
      }
    }
  }

  function setupAudioListeners() {
    els.btnPlayPause.addEventListener("click", () => {
      if (els.audioEl.paused) {
        els.audioEl.play().catch(() => {});
      } else {
        els.audioEl.pause();
      }
    });

    els.btnBack15.addEventListener("click", () => {
      seekToEpisodeTime(state.logicalTime - 15, { autoplay: !els.audioEl.paused });
    });

    els.btnFwd15.addEventListener("click", () => {
      seekToEpisodeTime(state.logicalTime + 15, { autoplay: !els.audioEl.paused });
    });

    els.btnSpeed.addEventListener("click", () => {
      state.speedIndex = (state.speedIndex + 1) % SPEED_STEPS.length;
      const rate = SPEED_STEPS[state.speedIndex];
      els.audioEl.playbackRate = rate;
      els.btnSpeed.textContent = `${rate.toFixed(rate % 1 === 0 ? 1 : 2).replace(/0$/, "")}×`;
    });

    els.playerSeek.addEventListener("input", () => {
      const target = Number(els.playerSeek.value);
      seekToEpisodeTime(target, { autoplay: !els.audioEl.paused });
    });

    els.audioEl.addEventListener("play", () => {
      els.playerDock.classList.add("is-playing");
    });

    els.audioEl.addEventListener("pause", () => {
      els.playerDock.classList.remove("is-playing");
    });

    els.audioEl.addEventListener("loadedmetadata", () => {
      if (!state.activeEpisode) return;
      const dur = getEpisodeLogicalDuration(state.activeEpisode);
      els.playerSeek.max = String(Math.max(1, Math.floor(dur)));
      els.playerTimeTotal.textContent = formatTime(dur);
    });

    els.audioEl.addEventListener("timeupdate", () => {
      if (!state.activeEpisode) return;
      const dur = getEpisodeLogicalDuration(state.activeEpisode);
      const audioDur = Number.isFinite(els.audioEl.duration) ? els.audioEl.duration : 0;
      let curSec = els.audioEl.currentTime;
      if (state.activeEpisode.is_demo && audioDur > 0 && dur > audioDur + 5) {
        curSec = (els.audioEl.currentTime / audioDur) * dur;
      }
      state.logicalTime = curSec;
      els.playerSeek.value = String(Math.floor(curSec));
      updateSeekVisual(curSec, dur);
      els.playerTimeCurrent.textContent = formatTime(curSec);
      updateActiveChapterAndTurn(curSec, { scrollIntoView: false });
    });
  }

  // --------------------------------------------------------------------------
  // Episode Selection & Deep-Link Jump
  // --------------------------------------------------------------------------

  async function selectEpisode(episodeId, { jumpSection = null, jumpSeconds = null } = {}) {
    state.activeEpisodeId = episodeId;
    state.speakerFilter = "ALL";
    state.transcriptQuery = "";
    renderEpisodeList();

    try {
      const ep = await apiGetEpisode(episodeId);
      state.activeEpisode = ep;
      renderReader(ep);
      loadAudioForEpisode(ep);
      refreshAskDrawerForEpisode(ep);

      if (jumpSeconds !== null && jumpSeconds !== undefined) {
        seekToEpisodeTime(Number(jumpSeconds), { autoplay: false, scrollIntoView: !jumpSection });
      }
      if (jumpSection) {
        const target = $(`sec-${jumpSection}`);
        const secNav = $("section-nav");
        if (secNav) {
          secNav.querySelectorAll(".nav-tab").forEach((t) => {
            t.classList.toggle("is-active", t.getAttribute("data-target") === `sec-${jumpSection}`);
          });
        }
        if (target) {
          requestAnimationFrame(() => {
            const top = Math.max(0, target.offsetTop - 112);
            els.readerScroll.scrollTo({ top, behavior: "instant" });
          });
        }
      } else if (jumpSeconds === null || jumpSeconds === undefined) {
        els.readerScroll.scrollTop = 0;
      }
    } catch (err) {
      els.readerContainer.innerHTML = `<div class="empty-state">Could not load episode: ${escapeHtml(err.message)}</div>`;
    }
  }

  // --------------------------------------------------------------------------
  // Global Cross-Episode Search
  // --------------------------------------------------------------------------

  function setupGlobalSearch() {
    els.globalSearchInput.addEventListener("input", () => {
      clearTimeout(state.searchDebounce);
      const q = els.globalSearchInput.value.trim();
      if (!q) {
        els.globalSearchResults.classList.add("hidden");
        return;
      }
      state.searchDebounce = setTimeout(async () => {
        try {
          const data = await apiSearch(q);
          renderGlobalSearchResults(data);
        } catch (_) {
          els.globalSearchResults.innerHTML = `<div class="search-empty">Search unavailable</div>`;
          els.globalSearchResults.classList.remove("hidden");
        }
      }, 160);
    });

    els.globalSearchInput.addEventListener("focus", () => {
      if (els.globalSearchInput.value.trim() && els.globalSearchResults.innerHTML.trim()) {
        els.globalSearchResults.classList.remove("hidden");
      }
    });

    document.addEventListener("click", (e) => {
      if (
        !els.globalSearchResults.contains(e.target) &&
        e.target !== els.globalSearchInput
      ) {
        els.globalSearchResults.classList.add("hidden");
      }
      const expMenu = $("export-menu");
      const expBtn = $("export-menu-btn");
      if (expMenu && expBtn && !expMenu.contains(e.target) && !expBtn.contains(e.target)) {
        expMenu.classList.add("hidden");
        expBtn.setAttribute("aria-expanded", "false");
      }
    });
  }

  function renderGlobalSearchResults(data) {
    const results = data.results || [];
    if (!results.length) {
      els.globalSearchResults.innerHTML = `<div class="search-empty">No matches for “${escapeHtml(data.query)}”</div>`;
      els.globalSearchResults.classList.remove("hidden");
      return;
    }

    const itemsHtml = results
      .slice(0, 15)
      .map(
        (hit) => `
          <button
            class="search-hit"
            type="button"
            data-ep="${escapeHtml(hit.episode_id)}"
            data-sec="${escapeHtml(hit.section)}"
            data-start="${hit.start !== null && hit.start !== undefined ? escapeHtml(hit.start) : ""}"
          >
            <div class="search-hit-meta">
              <span class="search-hit-tag">${escapeHtml(hit.section)}</span>
              ${hit.time ? `<span>${escapeHtml(hit.time)}</span>` : ""}
              <span class="search-hit-title">${escapeHtml(hit.episode_title)}</span>
            </div>
            <div class="search-hit-snippet">${highlightMatch(hit.snippet, data.query)}</div>
          </button>
        `
      )
      .join("");

    els.globalSearchResults.innerHTML = `
      <div class="search-result-header">${results.length} result${results.length === 1 ? "" : "s"} across library</div>
      ${itemsHtml}
    `;
    els.globalSearchResults.classList.remove("hidden");

    els.globalSearchResults.querySelectorAll(".search-hit").forEach((btn) => {
      btn.addEventListener("click", () => {
        const epId = btn.getAttribute("data-ep");
        const sec = btn.getAttribute("data-sec");
        const startRaw = btn.getAttribute("data-start");
        els.globalSearchResults.classList.add("hidden");
        if (epId) {
          selectEpisode(epId, {
            jumpSection: sec === "title" ? "summary" : sec,
            jumpSeconds: startRaw !== "" ? parseFloat(startRaw) : null,
          });
        }
      });
    });
  }

  // --------------------------------------------------------------------------
  // Ask This Episode — Grounded RAG Chat with Clickable [MM:SS] Citations
  // --------------------------------------------------------------------------

  const ASK_STOPWORDS = new Set([
    "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are",
    "was", "were", "be", "that", "this", "it", "as", "at", "by", "from", "about", "what",
    "why", "how", "when", "where", "who", "which", "do", "does", "did", "can", "could",
    "should", "would", "they", "we", "you", "episode", "podcast",
  ]);

  function tokenizeBilingual(text) {
    const s = String(text || "").toLowerCase();
    const toks = [];
    const words = s.match(/[a-z0-9][a-z0-9_.-]*/g) || [];
    for (const w of words) {
      if (w.length >= 2 && !ASK_STOPWORDS.has(w)) toks.push(w);
    }
    const cjkRuns = s.match(/[\u4e00-\u9fff]+/g) || [];
    for (const run of cjkRuns) {
      if (run.length === 1) {
        toks.push(run);
      } else {
        for (let i = 0; i < run.length - 1; i++) {
          toks.push(run.slice(i, i + 2));
        }
      }
    }
    return toks;
  }

  function parseTimestampSeconds(tsStr) {
    const parts = String(tsStr || "")
      .trim()
      .split(":")
      .map((p) => parseInt(p, 10));
    if (parts.some((n) => Number.isNaN(n))) return 0;
    if (parts.length === 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
    if (parts.length === 2) return parts[0] * 60 + parts[1];
    return 0;
  }

  function askEpisodeStatic(episode, question) {
    const q = String(question || "").trim();
    const notes = episode.notes || {};
    const meta = episode.metadata || {};
    const qTokens = tokenizeBilingual(q);
    const qSet = new Set(qTokens);
    const qIsZh = /[\u4e00-\u9fff]/.test(q);

    const candidates = [];
    for (const qa of notes.qas || []) {
      const blob = [qa.question, qa.answer, qa.question_zh, qa.answer_zh].filter(Boolean).join(" ");
      const snip = qIsZh && qa.answer_zh ? qa.answer_zh : qa.answer || "";
      candidates.push({
        kind: "qa",
        boost: 1.5,
        time: qa.timestamp || "00:00:00",
        start: Number(qa.start || 0),
        speaker: qa.answer_speaker || qa.question_speaker || "Guest",
        snippet: snip,
        blob,
      });
    }
    for (const hl of notes.highlights || []) {
      const blob = [hl.text, hl.translation, hl.speaker].filter(Boolean).join(" ");
      const snip = qIsZh && hl.translation ? hl.translation : hl.text || "";
      candidates.push({
        kind: "highlight",
        boost: 1.38,
        time: hl.time || "00:00:00",
        start: Number(hl.start || 0),
        speaker: hl.speaker || "Speaker",
        snippet: snip,
        blob,
      });
    }
    for (const ch of notes.chapters || []) {
      for (const t of ch.turns || []) {
        const blob = [t.text, t.translation, t.speaker, ch.title, ch.title_zh].filter(Boolean).join(" ");
        const snip = qIsZh && t.translation ? t.translation : t.text || "";
        candidates.push({
          kind: "turn",
          boost: 1.25,
          time: t.time || ch.time || "00:00:00",
          start: Number(t.start || ch.start || 0),
          speaker: t.speaker || "Speaker",
          snippet: snip,
          blob,
        });
      }
    }
    for (const tk of notes.takeaways || []) {
      const blob = [tk.text, tk.translation].filter(Boolean).join(" ");
      const snip = qIsZh && tk.translation ? tk.translation : tk.text || "";
      candidates.push({
        kind: "takeaway",
        boost: 1.15,
        time: "00:00:00",
        start: 0,
        speaker: "Takeaway",
        snippet: snip,
        blob,
      });
    }

    const scored = [];
    for (const c of candidates) {
      const cToks = new Set(tokenizeBilingual(c.blob));
      let overlap = 0;
      for (const tok of qSet) {
        if (cToks.has(tok)) overlap += 1;
      }
      if (q.length >= 3 && c.blob.toLowerCase().includes(q.toLowerCase())) {
        overlap += 3.0;
      }
      if (overlap > 0) {
        scored.push({ score: (overlap / (qSet.size + 1.5)) * c.boost, item: c });
      }
    }
    scored.sort((a, b) => b.score - a.score);

    let top = scored.slice(0, 3).map((s) => s.item);
    if (!top.length) {
      top = candidates.filter((c) => c.kind === "qa" || c.kind === "highlight").slice(0, 3);
    }

    const citations = [];
    const seen = new Set();
    const lines = [];
    for (const item of top) {
      const snip = String(item.snippet || "").trim();
      if (!snip || seen.has(snip.slice(0, 70))) continue;
      seen.add(snip.slice(0, 70));
      const ts = item.time || "00:00:00";
      const start = Number(item.start || 0);
      citations.push({
        time: ts,
        start,
        speaker: item.speaker || "Speaker",
        snippet: snip.slice(0, 260),
      });
      const prefix = start > 0 ? `[${ts}] ` : "";
      lines.push(`- ${prefix}${snip}`);
    }

    const title = meta.episode?.title || episode.episode_id;
    const intro = qIsZh
      ? `基于本期节目《${title}》的原文与结构化笔记，最相关的核心依据如下：`
      : `Grounded answer from **${title}**:`;
    return {
      answer: `${intro}\n\n${lines.join("\n")}`,
      citations,
      mode: "grounded",
      provider: null,
    };
  }

  async function askLibraryStatic(question) {
    const q = String(question || "").trim();
    const qTokens = tokenizeBilingual(q);
    const qSet = new Set(qTokens);
    const qIsZh = /[\u4e00-\u9fff]/.test(q);

    const episodes = [];
    for (const card of state.episodes || []) {
      try {
        const ep = await apiGetEpisode(card.episode_id);
        if (ep) episodes.push(ep);
      } catch (_) {}
    }

    const candidates = [];
    for (const ep of episodes) {
      const notes = ep.notes || {};
      const meta = ep.metadata || {};
      const epId = ep.episode_id;
      const epTitle = meta.episode?.title || epId;
      const podName = meta.podcast?.title || meta.podcast?.name || "";
      const head = `${epTitle} ${podName}`;

      for (const qa of notes.qas || []) {
        const blob = [head, qa.question, qa.answer, qa.question_zh, qa.answer_zh].filter(Boolean).join(" ");
        const snip = qIsZh && qa.answer_zh ? qa.answer_zh : qa.answer || "";
        candidates.push({
          episode_id: epId,
          episode_title: epTitle,
          podcast_name: podName,
          kind: "qa",
          boost: 1.45,
          time: qa.timestamp || "00:00:00",
          start: Number(qa.start || 0),
          speaker: qa.answer_speaker || qa.question_speaker || "Q&A",
          snippet: snip,
          blob,
        });
      }
      for (const hl of notes.highlights || []) {
        const blob = [head, hl.text, hl.translation, hl.speaker].filter(Boolean).join(" ");
        const snip = qIsZh && hl.translation ? hl.translation : hl.text || "";
        candidates.push({
          episode_id: epId,
          episode_title: epTitle,
          podcast_name: podName,
          kind: "highlight",
          boost: 1.38,
          time: hl.time || "00:00:00",
          start: Number(hl.start || 0),
          speaker: hl.speaker || "Highlight",
          snippet: snip,
          blob,
        });
      }
      for (const ch of notes.chapters || []) {
        for (const t of ch.turns || []) {
          const blob = [head, t.text, t.translation, t.speaker, ch.title, ch.title_zh].filter(Boolean).join(" ");
          const snip = qIsZh && t.translation ? t.translation : t.text || "";
          candidates.push({
            episode_id: epId,
            episode_title: epTitle,
            podcast_name: podName,
            kind: "turn",
            boost: 1.25,
            time: t.time || ch.time || "00:00:00",
            start: Number(t.start || ch.start || 0),
            speaker: t.speaker || "Speaker",
            snippet: snip,
            blob,
          });
        }
      }
      for (const tk of notes.takeaways || []) {
        const blob = [head, tk.text, tk.translation].filter(Boolean).join(" ");
        const snip = qIsZh && tk.translation ? tk.translation : tk.text || "";
        candidates.push({
          episode_id: epId,
          episode_title: epTitle,
          podcast_name: podName,
          kind: "takeaway",
          boost: 1.15,
          time: "00:00:00",
          start: 0,
          speaker: "Takeaway",
          snippet: snip,
          blob,
        });
      }
    }

    const scored = [];
    for (const c of candidates) {
      const cToks = new Set(tokenizeBilingual(c.blob));
      let overlap = 0;
      for (const tok of qSet) {
        if (cToks.has(tok)) overlap += 1;
      }
      if (q.length >= 3 && c.blob.toLowerCase().includes(q.toLowerCase())) {
        overlap += 3.0;
      }
      if (overlap > 0) {
        scored.push({ score: (overlap / (qSet.size + 1.5)) * c.boost, item: c });
      }
    }
    scored.sort((a, b) => b.score - a.score);

    const matchedEps = new Set(scored.map((s) => s.item.episode_id));
    const cap = matchedEps.size > 1 ? 2 : 4;
    const perEp = new Map();
    const top = [];
    for (const s of scored) {
      const id = s.item.episode_id;
      const cnt = perEp.get(id) || 0;
      if (cnt >= cap) continue;
      perEp.set(id, cnt + 1);
      top.push(s.item);
      if (top.length >= 4) break;
    }
    if (!top.length) {
      for (const ep of episodes) {
        const first = candidates.find((c) => c.episode_id === ep.episode_id && (c.kind === "highlight" || c.kind === "qa"));
        if (first) top.push(first);
      }
    }

    const citations = [];
    const seen = new Set();
    const lines = [];
    for (const item of top) {
      const snip = String(item.snippet || "").trim();
      const key = `${item.episode_id}::${snip.slice(0, 65)}`;
      if (!snip || seen.has(key)) continue;
      seen.add(key);
      const ts = item.time || "00:00:00";
      const start = Number(item.start || 0);
      const shortEp = item.episode_title.length > 38 ? `${item.episode_title.slice(0, 35)}…` : item.episode_title;
      citations.push({
        episode_id: item.episode_id,
        episode_title: item.episode_title,
        podcast_name: item.podcast_name,
        time: ts,
        start,
        speaker: item.speaker || "Speaker",
        snippet: snip.slice(0, 240),
      });
      const tsPart = start > 0 ? ` [${ts}]` : "";
      lines.push(`- **${shortEp}**${tsPart}: ${snip}`);
    }

    const spanCount = new Set(citations.map((c) => c.episode_id)).size;
    const intro = qIsZh
      ? `已在播客库全部 **${episodes.length}** 期节目中跨集检索（命中 **${spanCount}** 期）：`
      : `Searched across **${episodes.length} episodes** in your library (citations from **${spanCount}** episode${spanCount === 1 ? "" : "s"}):`;
    return {
      answer: `${intro}\n\n${lines.join("\n")}`,
      citations,
      mode: "grounded",
      provider: null,
      scope: "library",
      episodes_searched: episodes.length,
    };
  }

  async function apiAskLibrary(question) {
    if (IS_STATIC) {
      return askLibraryStatic(question);
    }
    const resp = await fetch("/api/ask", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ question, llm: "auto", top_k: 8 }),
    });
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.error || "Library ask request failed");
    return data;
  }

  async function apiAskEpisode(episode, question) {
    if (IS_STATIC) {
      return askEpisodeStatic(episode, question);
    }
    const resp = await fetch(`/api/episodes/${encodeURIComponent(episode.episode_id)}/ask`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ question, llm: "auto" }),
    });
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.error || "Ask request failed");
    return data;
  }

  function getStarterChips(episode) {
    if (state.askScope === "library") {
      return [
        "Compare local Apple Silicon MLX vs Ollama/Obsidian workflows across episodes",
        "How do these episodes avoid cloud transcription APIs?",
        "跨节目总结本地播客笔记与 Obsidian 沉淀的核心方法",
      ];
    }
    if (episode.episode_id === "demo-apple-silicon-local-podwise") {
      return [
        "Why Senko instead of HuggingFace Pyannote?",
        "What achieves 75× real-time speed on Apple Silicon?",
        "总结这期播客最核心的 3 个工程取舍",
      ];
    }
    if (!episode.notes?.is_bilingual) {
      return [
        "这期播客最核心的 3 个观点是什么？",
        "本地跑 Ollama 需要多大内存？",
        "为什么推荐结合 Obsidian 做播客笔记？",
      ];
    }
    return [
      "What are the 3 most important takeaways from this episode?",
      "Which quotes stood out most?",
      "总结这期节目的核心结论",
    ];
  }

  function formatInlineCitationsAndBold(rawText) {
    // Strictly escape HTML first, then convert **bold** and [HH:MM:SS] / [MM:SS] timestamps safely
    let html = escapeHtml(rawText || "");
    html = html.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
    html = html.replace(/\[(\d{1,2}:\d{2}(?::\d{2})?)\]/g, (_, ts) => {
      const sec = parseTimestampSeconds(ts);
      return `<button class="ts-pill ask-inline-ts" type="button" data-seek="${sec}" title="Jump audio to ${ts}">▶ ${ts}</button>`;
    });
    return html;
  }

  function renderAnswerHtml(answerText) {
    const lines = String(answerText || "").split(/\n+/);
    const blocks = [];
    let bulletBuf = [];
    const flushBullets = () => {
      if (bulletBuf.length) {
        blocks.push(`<ul>${bulletBuf.map((b) => `<li>${formatInlineCitationsAndBold(b)}</li>`).join("")}</ul>`);
        bulletBuf = [];
      }
    };
    for (const raw of lines) {
      const ln = raw.trim();
      if (!ln) continue;
      if (/^[-•*]\s+/.test(ln)) {
        bulletBuf.push(ln.replace(/^[-•*]\s+/, ""));
      } else {
        flushBullets();
        blocks.push(`<p>${formatInlineCitationsAndBold(ln)}</p>`);
      }
    }
    flushBullets();
    return blocks.join("") || `<p>${escapeHtml(answerText)}</p>`;
  }

  function renderAskMessages() {
    const isLibrary = state.askScope === "library";
    if (!isLibrary && !state.activeEpisode) return;
    const history = isLibrary
      ? state.askHistoryLibrary
      : state.askHistoryByEpisode.get(state.activeEpisode.episode_id) || [];

    if (!history.length) {
      const chips = getStarterChips(state.activeEpisode || {})
        .map((q) => `<button class="ask-chip" type="button" data-ask-q="${escapeHtml(q)}">✦ ${escapeHtml(q)}</button>`)
        .join("");
      const welcomeTitle = isLibrary
        ? `Chat across all ${(state.episodes || []).length} episodes`
        : "Chat with this episode";
      const welcomeDesc = isLibrary
        ? "Search your entire podcast archive in English or Chinese. Click any citation pill to <strong>switch episodes &amp; jump straight to that timestamp</strong>."
        : "Ask in English or Chinese. Every answer cites exact moments in the episode — click any <strong>[MM:SS]</strong> pill to seek the audio player.";
      els.askMessages.innerHTML = `
        <div class="ask-welcome-card">
          <div class="ask-welcome-title">${welcomeTitle}</div>
          <div class="ask-welcome-desc">
            ${welcomeDesc}
          </div>
          <div class="ask-chips">${chips}</div>
        </div>
      `;
      els.askMessages.querySelectorAll(".ask-chip").forEach((btn) => {
        btn.addEventListener("click", () => {
          const q = btn.getAttribute("data-ask-q");
          if (q) submitAskQuestion(q);
        });
      });
      return;
    }

    els.askMessages.innerHTML = history
      .map((msg) => {
        if (msg.role === "user") {
          return `<div class="ask-msg"><div class="ask-msg-user">${escapeHtml(msg.text)}</div></div>`;
        }
        const modeLabel =
          msg.mode === "llm"
            ? `Local LLM${msg.provider ? ` · ${msg.provider}` : ""}`
            : IS_STATIC
            ? isLibrary
              ? "Library RAG · Live Demo"
              : "Grounded RAG · Live Demo"
            : isLibrary
            ? "Library Citations"
            : "Grounded Citations";
        const citations = (msg.citations || []).filter((c) => c && c.snippet);
        const citationsHtml = citations.length
          ? `
            <div class="ask-citations">
              <div class="ask-citations-label">Cited Moments (${citations.length})</div>
              ${citations
                .slice(0, isLibrary ? 5 : 4)
                .map((c) => {
                  const epAttr = c.episode_id ? ` data-episode-id="${escapeHtml(c.episode_id)}"` : "";
                  const epBadge =
                    isLibrary && c.episode_title
                      ? `<span class="ask-citation-ep" title="${escapeHtml(c.episode_title)}">${escapeHtml(c.episode_title)}</span>`
                      : "";
                  const jumpHint =
                    isLibrary && c.episode_title
                      ? `Open ${c.episode_title} at ${c.time}`
                      : `Jump audio to ${c.time}`;
                  return `
                    <div class="ask-citation-card">
                      <div class="ask-citation-top">
                        <button class="ts-pill" type="button" data-seek="${escapeHtml(c.start || 0)}"${epAttr} title="${escapeHtml(jumpHint)}">
                          ▶ ${escapeHtml(c.time || formatTime(c.start || 0))}
                        </button>
                        ${epBadge}
                        <span class="ask-citation-speaker">${escapeHtml(c.speaker || "Speaker")}</span>
                      </div>
                      <div class="ask-citation-snippet">${escapeHtml(c.snippet)}</div>
                    </div>
                  `;
                })
                .join("")}
            </div>
          `
          : "";

        return `
          <div class="ask-msg">
            <div class="ask-msg-assistant">
              <div class="ask-msg-meta">
                <span>✦ ${isLibrary ? "PodLocal Library Answer" : "PodLocal Answer"}</span>
                <span class="mini-pill pill-bilingual">${escapeHtml(modeLabel)}</span>
              </div>
              <div class="ask-answer-body">${renderAnswerHtml(msg.answer)}</div>
              ${citationsHtml}
            </div>
          </div>
        `;
      })
      .join("");

    bindSeekButtons(els.askMessages);
    // Keep the latest user question bubble framed at the top of the drawer viewport
    const userBubbles = els.askMessages.querySelectorAll(".ask-msg-user");
    if (userBubbles.length) {
      const lastUserMsg = userBubbles[userBubbles.length - 1].closest(".ask-msg");
      if (lastUserMsg) {
        els.askMessages.scrollTop = Math.max(0, lastUserMsg.offsetTop - 14);
      }
    } else {
      els.askMessages.scrollTop = els.askMessages.scrollHeight;
    }
  }

  function setAskScope(scope) {
    state.askScope = scope === "library" ? "library" : "episode";
    if (els.askScopeEpisodeBtn && els.askScopeLibraryBtn) {
      const isLib = state.askScope === "library";
      els.askScopeEpisodeBtn.classList.toggle("is-active", !isLib);
      els.askScopeEpisodeBtn.setAttribute("aria-selected", String(!isLib));
      els.askScopeLibraryBtn.classList.toggle("is-active", isLib);
      els.askScopeLibraryBtn.setAttribute("aria-selected", String(isLib));
    }
    refreshAskDrawerForEpisode(state.activeEpisode);
  }

  function refreshAskDrawerForEpisode(episode) {
    const isLib = state.askScope === "library";
    const totalEps = (state.episodes || []).length;
    if (els.askScopeCount) {
      els.askScopeCount.textContent = String(totalEps);
    }
    if (els.askDrawerHeading) {
      els.askDrawerHeading.textContent = isLib ? "Ask Your Library" : "Ask This Episode";
    }
    if (isLib) {
      els.askDrawerSub.textContent = `Cross-episode RAG across ${totalEps} episode${totalEps === 1 ? "" : "s"} (⌘⇧J)`;
      els.askInput.placeholder = `Ask across all ${totalEps} episodes…`;
    } else {
      const title = episode?.metadata?.episode?.title || episode?.episode_id || "";
      els.askDrawerSub.textContent = title || "Grounded answers with clickable [MM:SS] timestamps";
      els.askInput.placeholder = "Ask a question about this episode…";
    }
    els.askModePill.textContent = IS_STATIC ? "Static RAG" : "Cited RAG";
    renderAskMessages();
  }

  function openAskDrawer(scope = null) {
    if (scope === "library" || scope === "episode") {
      state.askScope = scope;
    }
    state.askOpen = true;
    els.askDrawer.classList.remove("hidden");
    els.topbarAskBtn.classList.add("is-active");
    setAskScope(state.askScope);
    els.askInput.focus();
  }

  function closeAskDrawer() {
    state.askOpen = false;
    els.askDrawer.classList.add("hidden");
    els.topbarAskBtn.classList.remove("is-active");
  }

  function toggleAskDrawer() {
    if (state.askOpen) closeAskDrawer();
    else openAskDrawer();
  }

  async function submitAskQuestion(question) {
    const q = String(question || "").trim();
    const isLib = state.askScope === "library";
    if (!q || (!isLib && !state.activeEpisode) || state.askBusy) return;
    if (!state.askOpen) openAskDrawer();

    let history;
    if (isLib) {
      history = state.askHistoryLibrary;
    } else {
      const epId = state.activeEpisode.episode_id;
      history = state.askHistoryByEpisode.get(epId) || [];
      state.askHistoryByEpisode.set(epId, history);
    }
    history.push({ role: "user", text: q });
    els.askInput.value = "";
    state.askBusy = true;
    els.askSendBtn.disabled = true;
    renderAskMessages();

    try {
      const res = isLib
        ? await apiAskLibrary(q)
        : await apiAskEpisode(state.activeEpisode, q);
      history.push({
        role: "assistant",
        answer: res.answer || "",
        citations: res.citations || [],
        mode: res.mode || "grounded",
        provider: res.provider || null,
      });
      els.askModePill.textContent = res.mode === "llm" ? "Local LLM" : isLib ? "Library RAG" : "Grounded RAG";
    } catch (err) {
      history.push({
        role: "assistant",
        answer: `Could not answer right now: ${err.message}`,
        citations: [],
        mode: "grounded",
      });
    } finally {
      state.askBusy = false;
      els.askSendBtn.disabled = false;
      renderAskMessages();
    }
  }

  function setupAskDrawer() {
    els.topbarAskBtn.addEventListener("click", toggleAskDrawer);
    els.askCloseBtn.addEventListener("click", closeAskDrawer);
    if (els.askScopeEpisodeBtn) {
      els.askScopeEpisodeBtn.addEventListener("click", () => setAskScope("episode"));
    }
    if (els.askScopeLibraryBtn) {
      els.askScopeLibraryBtn.addEventListener("click", () => setAskScope("library"));
    }
    els.askClearBtn.addEventListener("click", () => {
      if (state.askScope === "library") {
        state.askHistoryLibrary = [];
        renderAskMessages();
      } else if (state.activeEpisode) {
        state.askHistoryByEpisode.set(state.activeEpisode.episode_id, []);
        renderAskMessages();
      }
    });
    els.askForm.addEventListener("submit", (e) => {
      e.preventDefault();
      submitAskQuestion(els.askInput.value);
    });
  }

  // --------------------------------------------------------------------------
  // Add Podcast Modal, RSS Feeds & OPML Import, Live Background Pipeline
  // --------------------------------------------------------------------------

  function switchModalTab(tab) {
    state.modalTab = tab;
    els.modalTabs.querySelectorAll(".modal-tab").forEach((btn) => {
      const active = btn.getAttribute("data-modal-tab") === tab;
      btn.classList.toggle("is-active", active);
      btn.setAttribute("aria-selected", String(active));
    });
    if (IS_STATIC) {
      els.addPodcastForm.classList.add("hidden");
      els.feedsPanel.classList.add("hidden");
      const showDiscover = tab === "discover";
      els.discoverPanel.classList.toggle("hidden", !showDiscover);
      els.staticDemoInstallBox.classList.toggle("hidden", showDiscover);
      if (showDiscover && els.discoverStaticNote) {
        els.discoverStaticNote.classList.remove("hidden");
      }
      return;
    }
    els.staticDemoInstallBox.classList.add("hidden");
    if (els.discoverStaticNote) els.discoverStaticNote.classList.add("hidden");
    els.discoverPanel.classList.toggle("hidden", tab !== "discover");
    els.addPodcastForm.classList.toggle("hidden", tab !== "single");
    els.feedsPanel.classList.toggle("hidden", tab !== "feeds");
    if (tab === "feeds") {
      loadSubscribedFeeds();
    } else if (tab === "discover") {
      els.discoverQueryInput.focus();
    } else {
      els.jobUrlInput.focus();
    }
  }

  async function loadSubscribedFeeds() {
    if (IS_STATIC) return;
    try {
      const resp = await fetch("/api/feeds");
      if (!resp.ok) return;
      const data = await resp.json();
      renderSubscribedFeeds(data.feeds || []);
    } catch (_) {}
  }

  function renderSubscribedFeeds(feeds) {
    els.feedsCount.textContent = String(feeds.length);
    if (!feeds.length) {
      els.feedsList.innerHTML = `<div class="feeds-empty">No RSS feeds subscribed yet. Add a feed or import OPML, then run <code>podlocal watch</code>.</div>`;
      return;
    }
    els.feedsList.innerHTML = feeds
      .map(
        (f) => `
          <div class="feed-row">
            <div class="feed-row-meta">
              <div class="feed-row-title">${escapeHtml(f.title || f.url)}</div>
              <div class="feed-row-url">${escapeHtml(f.url)}</div>
            </div>
            <button class="feed-remove-btn" type="button" data-remove-feed="${escapeHtml(f.id)}" title="Unsubscribe" aria-label="Remove feed">×</button>
          </div>
        `
      )
      .join("");
    els.feedsList.querySelectorAll("[data-remove-feed]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const id = btn.getAttribute("data-remove-feed");
        if (!id) return;
        const resp = await fetch(`/api/feeds/${encodeURIComponent(id)}`, { method: "DELETE" });
        if (resp.ok) {
          const data = await resp.json();
          renderSubscribedFeeds(data.feeds || []);
          showToast("Removed RSS feed");
        }
      });
    });
  }

  function openAddModal(tab = "single") {
    els.addModalBackdrop.classList.remove("hidden");
    els.modalTabs.classList.remove("hidden");
    switchModalTab(tab);
  }

  function closeAddModal() {
    els.addModalBackdrop.classList.add("hidden");
    clearInterval(state.jobPollTimer);
  }

  function setupBookmarklet() {
    if (!els.bookmarkletLink) return;
    const baseOrigin =
      !IS_STATIC && window.location && /^https?:\/\//i.test(window.location.origin)
        ? window.location.origin
        : "http://127.0.0.1:8765";
    const safeOrigin = baseOrigin.replace(/'/g, "");
    els.bookmarkletLink.setAttribute(
      "href",
      `javascript:void(window.open('${safeOrigin}/?add='+encodeURIComponent(location.href),'_blank'))`
    );
    els.bookmarkletLink.addEventListener("click", (e) => {
      e.preventDefault();
      showToast("Drag '🎙️ Send to PodLocal' to your bookmarks bar!");
    });
  }

  function handleAddQueryParam(rawAddUrl) {
    const cleanUrl = String(rawAddUrl || "").trim();
    if (!cleanUrl || /^(javascript|data):/i.test(cleanUrl)) return;
    openAddModal("single");
    if (IS_STATIC) {
      if (els.staticAddNotice) {
        els.staticAddNotice.textContent = `Local server required to process new URLs — run \`podlocal ui\` locally! Captured URL: ${cleanUrl}`;
        els.staticAddNotice.classList.remove("hidden");
      }
      return;
    }
    if (els.staticAddNotice) {
      els.staticAddNotice.classList.add("hidden");
    }
    els.jobUrlInput.value = cleanUrl;
    els.startJobBtn.focus();
  }

  // --------------------------------------------------------------------------
  // Built-in Podcast Discovery & Episode Browser (v0.4.0)
  // --------------------------------------------------------------------------

  const STATIC_DEMO_SHOWS = [
    {
      title: "Lex Fridman Podcast",
      author: "Lex Fridman",
      feed_url: "https://lexfridman.com/feed/podcast/",
      artwork_url: "",
      track_count: 450,
      genres: ["Technology", "Science"],
    },
    {
      title: "Acquired",
      author: "Ben Gilbert and David Rosenthal",
      feed_url: "https://feeds.transistor.fm/acquired",
      artwork_url: "",
      track_count: 195,
      genres: ["Business", "Technology"],
    },
    {
      title: "硅谷101",
      author: "硅谷101",
      feed_url: "https://feeds.fireside.fm/sv101/rss",
      artwork_url: "",
      track_count: 260,
      genres: ["Technology", "Business"],
    },
  ];

  async function runPodcastDiscovery(query, country) {
    const q = String(query || "").trim();
    if (!q) return;
    els.discoverEpisodesView.classList.add("hidden");
    els.discoverResults.classList.remove("hidden");

    if (IS_STATIC) {
      const qLow = q.toLowerCase();
      const filtered = STATIC_DEMO_SHOWS.filter(
        (s) => s.title.toLowerCase().includes(qLow) || s.author.toLowerCase().includes(qLow)
      );
      renderDiscoverShows(filtered.length ? filtered : STATIC_DEMO_SHOWS);
      return;
    }

    els.discoverResults.innerHTML = `<div class="feeds-empty">Searching podcasts for “${escapeHtml(q)}”…</div>`;
    els.discoverSearchBtn.disabled = true;
    try {
      const resp = await fetch(
        `/api/podcasts/search?q=${encodeURIComponent(q)}&country=${encodeURIComponent(country || "us")}&limit=12`
      );
      const data = await resp.json();
      if (!resp.ok) throw new Error(data.error || "Podcast search failed");
      renderDiscoverShows(data.results || []);
    } catch (err) {
      els.discoverResults.innerHTML = `<div class="feeds-empty">Search error: ${escapeHtml(err.message)}</div>`;
    } finally {
      els.discoverSearchBtn.disabled = false;
    }
  }

  function renderDiscoverShows(shows) {
    if (!shows.length) {
      els.discoverResults.innerHTML = `<div class="feeds-empty">No matching podcasts found. Try another title or storefront country.</div>`;
      return;
    }
    els.discoverResults.innerHTML = shows
      .map((show, idx) => {
        const art = safeUrl(show.artwork_url || "");
        const genre = (show.genres && show.genres[0]) || "Podcast";
        const countTag = show.track_count ? `${show.track_count} eps` : "";
        return `
          <div class="discover-card">
            ${art ? `<img class="discover-art" src="${escapeHtml(art)}" alt="" loading="lazy" />` : `<div class="discover-art" aria-hidden="true"></div>`}
            <div class="discover-meta">
              <div class="discover-title">${escapeHtml(show.title)}</div>
              <div class="discover-author">${escapeHtml(show.author || "Podcast")}</div>
              <div class="discover-tags">
                <span class="mini-pill">${escapeHtml(genre)}</span>
                ${countTag ? `<span class="mini-pill">${escapeHtml(countTag)}</span>` : ""}
              </div>
            </div>
            <div class="discover-actions">
              <button class="btn-primary" type="button" data-browse-idx="${idx}">Browse Episodes</button>
              <button class="btn-secondary" type="button" data-sub-idx="${idx}">+ Subscribe RSS</button>
            </div>
          </div>
        `;
      })
      .join("");

    els.discoverResults.querySelectorAll("[data-browse-idx]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const show = shows[parseInt(btn.getAttribute("data-browse-idx") || "0", 10)];
        if (show) openDiscoverEpisodes(show);
      });
    });

    els.discoverResults.querySelectorAll("[data-sub-idx]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const show = shows[parseInt(btn.getAttribute("data-sub-idx") || "0", 10)];
        if (!show) return;
        if (IS_STATIC) {
          showToast("Run `podlocal ui` locally to subscribe to RSS feeds");
          return;
        }
        try {
          const resp = await fetch("/api/feeds", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ url: show.feed_url, title: show.title }),
          });
          const data = await resp.json();
          if (!resp.ok) throw new Error(data.error || "Could not subscribe");
          btn.textContent = "✓ Subscribed";
          btn.disabled = true;
          showToast(`Subscribed to ${show.title}`);
        } catch (err) {
          showToast(`Subscribe error: ${err.message}`);
        }
      });
    });
  }

  async function openDiscoverEpisodes(show) {
    if (IS_STATIC) {
      showToast("Run `podlocal ui` locally to browse & transcribe live RSS episodes");
      return;
    }
    state.discoverCurrentFeed = show;
    els.discoverResults.classList.add("hidden");
    els.discoverEpisodesView.classList.remove("hidden");
    els.discoverEpShowTitle.textContent = show.title || "Podcast";
    els.discoverEpShowSub.textContent = "Loading recent episodes from RSS…";
    els.discoverSubFeedBtn.textContent = "+ Subscribe RSS";
    els.discoverSubFeedBtn.disabled = false;
    els.discoverEpisodesList.innerHTML = `<div class="feeds-empty">Fetching RSS feed…</div>`;

    try {
      const resp = await fetch(`/api/podcasts/episodes?feed_url=${encodeURIComponent(show.feed_url)}&limit=15`);
      const data = await resp.json();
      if (!resp.ok) throw new Error(data.error || "Could not load feed episodes");
      const eps = data.episodes || [];
      els.discoverEpShowSub.textContent = `${eps.length} recent of ${data.total_in_feed || eps.length} episodes`;
      if (!eps.length) {
        els.discoverEpisodesList.innerHTML = `<div class="feeds-empty">No playable audio episodes found in this feed.</div>`;
        return;
      }
      els.discoverEpisodesList.innerHTML = eps
        .map(
          (ep, idx) => `
            <div class="discover-ep-row">
              <div class="discover-ep-body">
                <div class="discover-ep-title">${escapeHtml(ep.title)}</div>
                <div class="discover-ep-info">${escapeHtml(ep.published || "")}${ep.duration ? ` · ${escapeHtml(ep.duration)}` : ""}</div>
                ${ep.summary ? `<div class="discover-ep-summary">${escapeHtml(ep.summary)}</div>` : ""}
              </div>
              <button class="btn-primary" type="button" data-proc-ep="${idx}" style="height:31px;font-size:12px;padding:0 12px;">Process</button>
            </div>
          `
        )
        .join("");

      els.discoverEpisodesList.querySelectorAll("[data-proc-ep]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const ep = eps[parseInt(btn.getAttribute("data-proc-ep") || "0", 10)];
          if (!ep) return;
          startPipelineJob({
            url: show.feed_url,
            guid: ep.guid || undefined,
            episode_index: ep.episode_index || 0,
            displayTitle: ep.title,
          });
        });
      });
    } catch (err) {
      els.discoverEpisodesList.innerHTML = `<div class="feeds-empty">Failed to load episodes: ${escapeHtml(err.message)}</div>`;
    }
  }

  async function startPipelineJob({ url, guid, episode_index, displayTitle } = {}) {
    switchModalTab("single");
    els.jobUrlInput.value = url || "";
    els.startJobBtn.disabled = true;
    els.jobProgressBox.classList.remove("hidden");
    els.jobStageLabel.textContent = displayTitle ? `Starting: ${displayTitle}` : "Submitting job…";
    els.jobPercent.textContent = "5%";
    els.jobProgressFill.style.width = "5%";
    els.jobLog.textContent = "";

    const payload = {
      url,
      backend: els.jobBackendSelect.value,
      llm: els.jobLlmSelect.value,
    };
    const chosenTarget = els.jobTargetLangSelect ? els.jobTargetLangSelect.value : "";
    if (chosenTarget) payload.target_lang = chosenTarget;
    if (guid) payload.guid = guid;
    if (episode_index) payload.episode_index = episode_index;

    try {
      const resp = await fetch("/api/jobs", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      const job = await resp.json();
      if (!resp.ok) throw new Error(job.error || "Could not start job");
      pollJob(job.job_id);
    } catch (err) {
      els.jobStageLabel.textContent = `Error: ${err.message}`;
      els.startJobBtn.disabled = false;
    }
  }

  // --------------------------------------------------------------------------
  // AI & Language Settings Modal (v0.4.0)
  // --------------------------------------------------------------------------

  async function loadSettingsData() {
    const url = IS_STATIC ? "./data/settings_presets.json" : "/api/settings";
    const resp = await fetch(url);
    if (!resp.ok) throw new Error(`Failed to load settings (${resp.status})`);
    const data = await resp.json();
    state.settingsData = data;
    return data;
  }

  function renderSettingsPresetGrid() {
    const data = state.settingsData;
    if (!data) return;
    const presets = data.presets || [];
    const statuses = data.providers_status || {};

    els.settingsPresetGrid.innerHTML = presets
      .map((p) => {
        const selected = p.id === state.selectedProviderId ? "is-selected" : "";
        const st = statuses[p.id] || {};
        const isReady = !p.requires_api_key || Boolean(st.has_api_key);
        return `
          <button
            class="preset-card ${selected}"
            type="button"
            role="radio"
            aria-checked="${selected ? "true" : "false"}"
            data-preset-id="${escapeHtml(p.id)}"
          >
            <div class="preset-card-top">
              <span class="preset-card-name">${escapeHtml(p.name)}</span>
              ${isReady && !IS_STATIC ? `<span class="preset-ready-dot" title="Ready"></span>` : ""}
            </div>
            ${p.badge ? `<span class="preset-card-badge">${escapeHtml(p.badge)}</span>` : ""}
          </button>
        `;
      })
      .join("");

    els.settingsPresetGrid.querySelectorAll(".preset-card").forEach((card) => {
      card.addEventListener("click", () => {
        const pid = card.getAttribute("data-preset-id");
        if (pid) {
          state.selectedProviderId = pid;
          state.clearSavedKeyFlag = false;
          renderSettingsPresetGrid();
          renderSettingsProviderDetail(pid);
        }
      });
    });
  }

  function renderSettingsProviderDetail(providerId) {
    const data = state.settingsData;
    if (!data) return;
    const presets = data.presets || [];
    const preset = presets.find((p) => p.id === providerId) || presets[0];
    if (!preset) return;

    const status = (data.providers_status && data.providers_status[preset.id]) || {};
    const activeLlm = data.llm || {};
    const isActiveProvider = activeLlm.provider === preset.id;

    els.settingsProviderName.textContent = preset.name;
    els.settingsProviderBadge.textContent = preset.badge || preset.id;
    els.settingsProviderBadge.classList.toggle("hidden", !preset.badge);
    els.settingsProviderDesc.textContent = preset.description || "";

    const linkUrl = safeUrl(preset.key_url || preset.docs_url || "");
    if (linkUrl) {
      els.settingsKeyLink.href = linkUrl;
      els.settingsKeyLink.textContent = !preset.requires_api_key
        ? "Download / Docs ↗"
        : preset.key_url
        ? preset.badge && /free/i.test(preset.badge)
          ? "Get Free Key ↗"
          : "Get API Key ↗"
        : "Setup Docs ↗";
      els.settingsKeyLink.classList.remove("hidden");
    } else {
      els.settingsKeyLink.classList.add("hidden");
    }

    if (preset.setup_hint) {
      els.settingsSetupHint.textContent = preset.setup_hint;
      els.settingsSetupHint.classList.remove("hidden");
    } else {
      els.settingsSetupHint.classList.add("hidden");
    }

    const savedModel = status.model || (isActiveProvider ? activeLlm.model : "") || preset.default_model || "";
    const savedBase = status.base_url || (isActiveProvider ? activeLlm.base_url : "") || preset.default_base_url || "";
    els.settingsModelInput.value = savedModel;
    els.settingsBaseUrlInput.value = savedBase;

    const suggested = preset.suggested_models || [];
    els.settingsModelChips.innerHTML = suggested
      .slice(0, 4)
      .map((m) => `<button class="model-chip" type="button" data-model-chip="${escapeHtml(m)}">${escapeHtml(m)}</button>`)
      .join("");
    els.settingsModelChips.querySelectorAll("[data-model-chip]").forEach((btn) => {
      btn.addEventListener("click", () => {
        els.settingsModelInput.value = btn.getAttribute("data-model-chip") || "";
      });
    });

    const requiresKey = Boolean(preset.requires_api_key);
    els.settingsApiKeyField.classList.toggle("hidden", !requiresKey);
    els.settingsKeylessNote.classList.toggle("hidden", requiresKey);
    els.settingsApiKeyInput.value = "";
    els.settingsTestStatus.classList.add("hidden");

    if (requiresKey) {
      const hasKey = Boolean(status.has_api_key) && !state.clearSavedKeyFlag;
      const masked = status.api_key_masked || (isActiveProvider ? activeLlm.api_key_masked : "") || "";
      if (hasKey && masked) {
        const srcTag = status.api_key_source === "env" ? "env" : "saved";
        els.settingsSavedKeyBadge.textContent = `${srcTag}: ${masked}`;
        els.settingsSavedKeyBadge.classList.remove("hidden");
        els.settingsClearKeyBtn.classList.toggle("hidden", status.api_key_source !== "config");
      } else {
        els.settingsSavedKeyBadge.classList.add("hidden");
        els.settingsClearKeyBtn.classList.add("hidden");
      }
    }
  }

  function renderSettingsTargetLanguages() {
    const data = state.settingsData;
    if (!data) return;
    const langs = data.target_languages || [];
    els.settingsTargetLang.innerHTML = langs
      .map(
        (l) =>
          `<option value="${escapeHtml(l.code)}" ${l.code === data.target_language ? "selected" : ""}>${escapeHtml(
            l.label || l.native_label || l.code
          )}</option>`
      )
      .join("");
  }

  async function refreshSettingsRuntimeDoctor() {
    if (!els.settingsRuntimeDoctor) return;
    if (IS_STATIC) {
      els.settingsRuntimeDoctor.classList.add("hidden");
      return;
    }
    try {
      const resp = await fetch("/api/doctor");
      if (!resp.ok) return;
      const doc = await resp.json();
      const aud = doc.audio_tools || {};
      const asr = doc.asr_packages || {};
      const lib = doc.episodes_library || {};

      const audioStr = aud.afconvert && aud.ffmpeg
        ? "afconvert + ffmpeg ✓"
        : aud.afconvert
        ? "afconvert ✓"
        : aud.ffmpeg
        ? "ffmpeg ✓"
        : "install ffmpeg for MP3/M4A decode";

      const asrStr = asr.mlx_audio && asr.senko
        ? "Apple Silicon MLX + Senko ✓"
        : asr.mlx_audio
        ? "Apple Silicon MLX ✓"
        : asr.faster_whisper
        ? "faster-whisper ✓"
        : "install faster-whisper or mlx-audio";

      const count = typeof lib.readable_episodes_count === "number" ? lib.readable_episodes_count : 0;
      const parts = [
        `Audio: ${audioStr}`,
        `Local ASR: ${asrStr}`,
        `Library: ${count} readable episode${count === 1 ? "" : "s"}`,
      ];
      if (doc.auth_enabled) parts.push("Token Auth: active ✓");

      let html = `<strong>Local Runtime</strong> · ${escapeHtml(parts.join(" · "))}`;
      if (lib.hint) {
        html += `<br /><span>${escapeHtml(String(lib.hint))}</span>`;
      }
      els.settingsRuntimeDoctor.innerHTML = html;
      els.settingsRuntimeDoctor.classList.remove("hidden");
    } catch (_) {
      els.settingsRuntimeDoctor.classList.add("hidden");
    }
  }

  async function openSettingsModal() {
    els.settingsModalBackdrop.classList.remove("hidden");
    els.settingsStaticBanner.classList.toggle("hidden", !IS_STATIC);
    if (els.settingsRuntimeDoctor && IS_STATIC) {
      els.settingsRuntimeDoctor.classList.add("hidden");
    }
    els.saveSettingsBtn.textContent = IS_STATIC ? "Close Demo Preview" : "Save Settings";
    refreshSettingsRuntimeDoctor();
    try {
      const data = await loadSettingsData();
      state.selectedProviderId = (data.llm && data.llm.provider) || "ollama";
      state.clearSavedKeyFlag = false;
      renderSettingsPresetGrid();
      renderSettingsProviderDetail(state.selectedProviderId);
      renderSettingsTargetLanguages();
    } catch (err) {
      showToast(`Could not load settings: ${err.message}`);
    }
  }

  function closeSettingsModal() {
    els.settingsModalBackdrop.classList.add("hidden");
  }

  function setupSettingsModal() {
    els.topbarSettingsBtn.addEventListener("click", openSettingsModal);
    els.closeSettingsBtn.addEventListener("click", closeSettingsModal);
    els.cancelSettingsBtn.addEventListener("click", closeSettingsModal);
    els.settingsModalBackdrop.addEventListener("click", (e) => {
      if (e.target === els.settingsModalBackdrop) closeSettingsModal();
    });

    els.settingsClearKeyBtn.addEventListener("click", () => {
      state.clearSavedKeyFlag = true;
      els.settingsApiKeyInput.value = "";
      els.settingsSavedKeyBadge.classList.add("hidden");
      els.settingsClearKeyBtn.classList.add("hidden");
      showToast("Saved key marked for removal — click Save Settings to apply");
    });

    els.settingsTestBtn.addEventListener("click", async () => {
      if (IS_STATIC) {
        els.settingsTestStatus.textContent = "Demo mode — run `podlocal ui` locally to test live connections";
        els.settingsTestStatus.className = "test-status is-ok";
        return;
      }
      els.settingsTestBtn.disabled = true;
      els.settingsTestStatus.textContent = "Testing connection…";
      els.settingsTestStatus.className = "test-status";
      try {
        const resp = await fetch("/api/settings/test", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            provider: state.selectedProviderId,
            model: els.settingsModelInput.value.trim(),
            base_url: els.settingsBaseUrlInput.value.trim(),
            api_key: els.settingsApiKeyInput.value.trim(),
          }),
        });
        const res = await resp.json();
        const ok = Boolean(res.ok);
        const ms = res.latency_ms ? ` · ${res.latency_ms}ms` : "";
        els.settingsTestStatus.textContent = `${ok ? "✓" : "✕"} ${res.message || (ok ? "Connected" : "Failed")}${ms}`;
        els.settingsTestStatus.className = `test-status ${ok ? "is-ok" : "is-err"}`;
      } catch (err) {
        els.settingsTestStatus.textContent = `✕ ${err.message}`;
        els.settingsTestStatus.className = "test-status is-err";
      } finally {
        els.settingsTestBtn.disabled = false;
      }
    });

    els.settingsForm.addEventListener("submit", async (e) => {
      e.preventDefault();
      if (IS_STATIC) {
        closeSettingsModal();
        return;
      }
      els.saveSettingsBtn.disabled = true;
      try {
        const payload = {
          provider: state.selectedProviderId,
          model: els.settingsModelInput.value.trim(),
          base_url: els.settingsBaseUrlInput.value.trim(),
          target_language: els.settingsTargetLang.value,
        };
        const keyVal = els.settingsApiKeyInput.value.trim();
        if (keyVal) {
          payload.api_key = keyVal;
        } else if (state.clearSavedKeyFlag) {
          payload.clear_api_key = true;
        }

        const resp = await fetch("/api/settings", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        });
        const updated = await resp.json();
        if (!resp.ok) throw new Error(updated.error || "Could not save settings");
        state.settingsData = updated;
        state.clearSavedKeyFlag = false;
        showToast(`Saved ${state.selectedProviderId} + target language (${updated.target_language})`);
        closeSettingsModal();
      } catch (err) {
        showToast(`Save failed: ${err.message}`);
      } finally {
        els.saveSettingsBtn.disabled = false;
      }
    });
  }

  function setupAddPodcastModal() {
    setupBookmarklet();
    els.addPodcastBtn.addEventListener("click", () => {
      if (els.staticAddNotice) els.staticAddNotice.classList.add("hidden");
      openAddModal("single");
    });
    if (els.discoverPodcastBtn) {
      els.discoverPodcastBtn.addEventListener("click", () => {
        if (els.staticAddNotice) els.staticAddNotice.classList.add("hidden");
        openAddModal("discover");
      });
    }
    if (els.discoverSearchForm) {
      els.discoverSearchForm.addEventListener("submit", (e) => {
        e.preventDefault();
        runPodcastDiscovery(els.discoverQueryInput.value, els.discoverCountrySelect.value);
      });
    }
    if (els.discoverChips) {
      els.discoverChips.querySelectorAll("[data-discover-q]").forEach((chip) => {
        chip.addEventListener("click", () => {
          const q = chip.getAttribute("data-discover-q") || "";
          const c = chip.getAttribute("data-discover-country") || "us";
          els.discoverQueryInput.value = q;
          els.discoverCountrySelect.value = c;
          runPodcastDiscovery(q, c);
        });
      });
    }
    if (els.discoverBackBtn) {
      els.discoverBackBtn.addEventListener("click", () => {
        els.discoverEpisodesView.classList.add("hidden");
        els.discoverResults.classList.remove("hidden");
      });
    }
    if (els.discoverSubFeedBtn) {
      els.discoverSubFeedBtn.addEventListener("click", async () => {
        const show = state.discoverCurrentFeed;
        if (!show || IS_STATIC) return;
        try {
          const resp = await fetch("/api/feeds", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ url: show.feed_url, title: show.title }),
          });
          if (!resp.ok) throw new Error("Subscribe failed");
          els.discoverSubFeedBtn.textContent = "✓ Subscribed";
          els.discoverSubFeedBtn.disabled = true;
          showToast(`Subscribed to ${show.title}`);
        } catch (err) {
          showToast(`Subscribe error: ${err.message}`);
        }
      });
    }
    els.closeModalBtn.addEventListener("click", closeAddModal);
    els.cancelModalBtn.addEventListener("click", closeAddModal);
    els.closeStaticModalBtn.addEventListener("click", closeAddModal);
    els.addModalBackdrop.addEventListener("click", (e) => {
      if (e.target === els.addModalBackdrop) closeAddModal();
    });

    els.modalTabs.querySelectorAll(".modal-tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        switchModalTab(btn.getAttribute("data-modal-tab") || "single");
      });
    });

    // Add single RSS feed
    els.addFeedBtn.addEventListener("click", async () => {
      const url = els.feedUrlInput.value.trim();
      if (!url) return;
      try {
        const resp = await fetch("/api/feeds", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ url }),
        });
        const data = await resp.json();
        if (!resp.ok) throw new Error(data.error || "Could not add feed");
        els.feedUrlInput.value = "";
        renderSubscribedFeeds(data.feeds || []);
        showToast("Subscribed to RSS feed");
      } catch (err) {
        showToast(`Feed error: ${err.message}`);
      }
    });

    // Load OPML file into textarea on selection
    els.opmlFileInput.addEventListener("change", async () => {
      const file = els.opmlFileInput.files && els.opmlFileInput.files[0];
      if (!file) return;
      els.opmlTextInput.value = await file.text();
    });

    // Import OPML XML
    els.importOpmlBtn.addEventListener("click", async () => {
      const opml = els.opmlTextInput.value.trim();
      if (!opml) {
        showToast("Select an .opml file or paste OPML XML first");
        return;
      }
      try {
        const resp = await fetch("/api/feeds", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ opml }),
        });
        const data = await resp.json();
        if (!resp.ok) throw new Error(data.error || "OPML import failed");
        els.opmlTextInput.value = "";
        renderSubscribedFeeds(data.feeds || []);
        const addedCount = (data.added || []).length;
        showToast(`Imported ${addedCount} RSS feed${addedCount === 1 ? "" : "s"}`);
      } catch (err) {
        showToast(`OPML error: ${err.message}`);
      }
    });

    els.addPodcastForm.addEventListener("submit", async (e) => {
      e.preventDefault();
      const url = els.jobUrlInput.value.trim();
      if (!url) return;
      await startPipelineJob({ url });
    });
  }

  function pollJob(jobId) {
    clearInterval(state.jobPollTimer);
    const check = async () => {
      try {
        const resp = await fetch(`/api/jobs/${encodeURIComponent(jobId)}`);
        if (!resp.ok) return;
        const job = await resp.json();
        const pct = Math.max(0, Math.min(100, Number(job.percent || 0)));
        els.jobStageLabel.textContent = `Stage: ${job.stage}`;
        els.jobPercent.textContent = `${pct}%`;
        els.jobProgressFill.style.width = `${pct}%`;
        els.jobLog.textContent = (job.logs || []).join("\n");
        els.jobLog.scrollTop = els.jobLog.scrollHeight;

        if (job.status === "done") {
          clearInterval(state.jobPollTimer);
          els.startJobBtn.disabled = false;
          showToast("Episode processed and added to library!");
          await refreshLibrary(job.episode_id);
          setTimeout(closeAddModal, 700);
          setTimeout(maybeShowAhaStarBanner, 1200);
        } else if (job.status === "error") {
          clearInterval(state.jobPollTimer);
          els.startJobBtn.disabled = false;
          els.jobStageLabel.textContent = `Failed: ${job.error || "Unknown error"}`;
        }
      } catch (_) {}
    };
    check();
    state.jobPollTimer = setInterval(check, 1200);
  }

  // --------------------------------------------------------------------------
  // Keyboard Shortcuts
  // --------------------------------------------------------------------------

  function setupKeyboardShortcuts() {
    document.addEventListener("keydown", (e) => {
      const tag = (e.target && e.target.tagName) || "";
      const typing = ["INPUT", "TEXTAREA", "SELECT"].includes(tag);

      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        els.globalSearchInput.focus();
        els.globalSearchInput.select();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "j") {
        e.preventDefault();
        if (e.shiftKey) {
          openAskDrawer("library");
        } else {
          toggleAskDrawer();
        }
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key === ",") {
        e.preventDefault();
        openSettingsModal();
        return;
      }
      if (e.key === "Escape") {
        els.globalSearchResults.classList.add("hidden");
        closeAddModal();
        closeSettingsModal();
        if (state.askOpen && !typing) closeAskDrawer();
        return;
      }
      if (typing) return;

      if (e.code === "Space" && state.activeEpisode?.has_audio) {
        e.preventDefault();
        els.btnPlayPause.click();
      } else if (e.key === "ArrowLeft" && state.activeEpisode?.has_audio) {
        e.preventDefault();
        els.btnBack15.click();
      } else if (e.key === "ArrowRight" && state.activeEpisode?.has_audio) {
        e.preventDefault();
        els.btnFwd15.click();
      }
    });
  }

  // --------------------------------------------------------------------------
  // Bootstrap
  // --------------------------------------------------------------------------

  async function refreshLibrary(selectId = null) {
    const data = await apiListEpisodes();
    state.episodes = data.episodes || [];
    state.demoMode = Boolean(data.demo_mode || IS_STATIC);

    els.demoBannerChip.classList.toggle("hidden", !state.demoMode);
    els.modeIndicator.textContent = IS_STATIC ? "Static Demo" : "100% Local";

    renderEpisodeList();

    const params = new URLSearchParams(window.location.search);
    const paramEp = params.get("episode");
    const paramSection = params.get("section");
    const paramLang = params.get("lang");
    const paramSeek = params.get("seek");
    if (paramLang && ["bilingual", "en", "zh"].includes(paramLang)) {
      state.langMode = paramLang;
    }

    const targetId =
      selectId ||
      (paramEp && state.episodes.some((e) => e.episode_id === paramEp) ? paramEp : null) ||
      (state.episodes[0] && state.episodes[0].episode_id) ||
      null;

    if (targetId) {
      await selectEpisode(targetId, {
        jumpSection: paramSection,
        jumpSeconds: paramSeek !== null ? parseFloat(paramSeek) : null,
      });
    }
  }

  async function init() {
    initTheme();
    els.themeToggle.addEventListener("click", toggleTheme);
    els.sidebarToggle.addEventListener("click", () => {
      els.sidebar.classList.toggle("is-open");
    });

    setupAudioListeners();
    setupGlobalSearch();
    setupAskDrawer();
    setupAddPodcastModal();
    setupSettingsModal();
    setupQuoteCardModal();
    setupKeyboardShortcuts();

    let apiReady = false;
    try {
      await refreshLibrary();
      apiReady = true;
    } catch (err) {
      els.readerContainer.innerHTML = `<div class="empty-state">Failed to connect to PodLocal API: ${escapeHtml(err.message)}</div>`;
    }
    const appShellEl = document.getElementById("app-shell");
    if (appShellEl) {
      appShellEl.dataset.podlocalReady = apiReady ? "true" : "error";
    }

    // Optional URL search query preload (e.g. ?q=CoreML) or Ask drawer preload (?ask=1 or ?ask=<question>)
    const params = new URLSearchParams(window.location.search);
    const q = params.get("q");
    if (q) {
      els.globalSearchInput.value = q;
      const data = await apiSearch(q);
      renderGlobalSearchResults(data);
    }
    const askParam = params.get("ask");
    const scopeParam = params.get("scope") === "library" || params.get("ask_all") === "1" ? "library" : "episode";
    if (askParam || params.get("ask_all")) {
      openAskDrawer(scopeParam);
      if (askParam && askParam !== "1" && askParam !== "true") {
        await submitAskQuestion(askParam);
      }
    }
    const addParam = params.get("add");
    if (addParam) {
      handleAddQueryParam(addParam);
    }
    if (params.get("settings") === "1") {
      await openSettingsModal();
    } else if (params.get("discover") === "1") {
      openAddModal("discover");
    }
  }

  document.addEventListener("DOMContentLoaded", init);
})();
