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
  };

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
    libraryCount: $("library-count"),
    episodeList: $("episode-list"),
    modeIndicator: $("mode-indicator"),
    topbarBreadcrumb: $("topbar-breadcrumb"),
    demoBannerChip: $("demo-banner-chip"),
    readerScroll: $("reader-scroll"),
    readerContainer: $("reader-container"),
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
    addPodcastForm: $("add-podcast-form"),
    staticDemoInstallBox: $("static-demo-install-box"),
    jobUrlInput: $("job-url-input"),
    jobBackendSelect: $("job-backend-select"),
    jobLlmSelect: $("job-llm-select"),
    startJobBtn: $("start-job-btn"),
    jobProgressBox: $("job-progress-box"),
    jobStageLabel: $("job-stage-label"),
    jobPercent: $("job-percent"),
    jobProgressFill: $("job-progress-fill"),
    jobLog: $("job-log"),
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
        const langBadge = ep.is_bilingual
          ? `<span class="mini-pill pill-bilingual">EN↔ZH</span>`
          : `<span class="mini-pill pill-zh">${escapeHtml((ep.primary_language || "ZH").toUpperCase().slice(0, 2))}</span>`;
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
              <button class="ts-pill" type="button" data-seek="${escapeHtml(turn.start || 0)}" data-turn-index="${curIdx}">
                ▶ ${escapeHtml(turn.time || formatTime(turn.start || 0))}
              </button>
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

    const langToggleHtml = isBilingual
      ? `
        <div class="segmented-control" id="lang-toggle" role="group" aria-label="Language display mode">
          <button class="seg-btn ${state.langMode === "bilingual" ? "is-active" : ""}" type="button" data-lang="bilingual">
            <span class="purple-dot"></span>Bilingual
          </button>
          <button class="seg-btn ${state.langMode === "en" ? "is-active" : ""}" type="button" data-lang="en">EN</button>
          <button class="seg-btn ${state.langMode === "zh" ? "is-active" : ""}" type="button" data-lang="zh">中文</button>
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

    // Click-to-seek on every timestamp pill
    bindSeekButtons(els.readerContainer);
  }

  function bindSeekButtons(root) {
    root.querySelectorAll("[data-seek]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const sec = parseFloat(btn.getAttribute("data-seek") || "0");
        const turnIdxAttr = btn.getAttribute("data-turn-index");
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
  // Add Podcast Modal & Live Background Pipeline Tracker
  // --------------------------------------------------------------------------

  function openAddModal() {
    els.addModalBackdrop.classList.remove("hidden");
    if (IS_STATIC) {
      els.addPodcastForm.classList.add("hidden");
      els.staticDemoInstallBox.classList.remove("hidden");
    } else {
      els.staticDemoInstallBox.classList.add("hidden");
      els.addPodcastForm.classList.remove("hidden");
      els.jobUrlInput.focus();
    }
  }

  function closeAddModal() {
    els.addModalBackdrop.classList.add("hidden");
    clearInterval(state.jobPollTimer);
  }

  function setupAddPodcastModal() {
    els.addPodcastBtn.addEventListener("click", openAddModal);
    els.closeModalBtn.addEventListener("click", closeAddModal);
    els.cancelModalBtn.addEventListener("click", closeAddModal);
    els.closeStaticModalBtn.addEventListener("click", closeAddModal);
    els.addModalBackdrop.addEventListener("click", (e) => {
      if (e.target === els.addModalBackdrop) closeAddModal();
    });

    els.addPodcastForm.addEventListener("submit", async (e) => {
      e.preventDefault();
      const url = els.jobUrlInput.value.trim();
      if (!url) return;

      els.startJobBtn.disabled = true;
      els.jobProgressBox.classList.remove("hidden");
      els.jobStageLabel.textContent = "Submitting job…";
      els.jobPercent.textContent = "5%";
      els.jobProgressFill.style.width = "5%";
      els.jobLog.textContent = "";

      try {
        const resp = await fetch("/api/jobs", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            url,
            backend: els.jobBackendSelect.value,
            llm: els.jobLlmSelect.value,
          }),
        });
        const job = await resp.json();
        if (!resp.ok) throw new Error(job.error || "Could not start job");
        pollJob(job.job_id);
      } catch (err) {
        els.jobStageLabel.textContent = `Error: ${err.message}`;
        els.startJobBtn.disabled = false;
      }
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
      if (e.key === "Escape") {
        els.globalSearchResults.classList.add("hidden");
        closeAddModal();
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
    setupAddPodcastModal();
    setupKeyboardShortcuts();

    try {
      await refreshLibrary();
    } catch (err) {
      els.readerContainer.innerHTML = `<div class="empty-state">Failed to connect to PodLocal API: ${escapeHtml(err.message)}</div>`;
    }

    // Optional URL search query preload (e.g. ?q=CoreML)
    const params = new URLSearchParams(window.location.search);
    const q = params.get("q");
    if (q) {
      els.globalSearchInput.value = q;
      const data = await apiSearch(q);
      renderGlobalSearchResults(data);
    }
  }

  document.addEventListener("DOMContentLoaded", init);
})();
