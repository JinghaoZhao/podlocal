"use strict";

const obsidian = require("obsidian");

const DEFAULT_SETTINGS = {
  serverUrl: "http://127.0.0.1:8765",
  apiToken: "",
  vaultFolder: "Podcasts",
  splitTranscript: true,
  transcriptSubdir: "Transcripts",
  overwriteExisting: false,
  excludeDemoEpisodes: true,
  defaultAskLlmMode: "auto",
};

function cleanBaseUrl(raw) {
  return String(raw || "http://127.0.0.1:8765").trim().replace(/\/+$/, "");
}

function buildAuthHeaders(token, extra) {
  const headers = Object.assign({ Accept: "application/json" }, extra || {});
  const trimmed = String(token || "").trim();
  if (trimmed) {
    headers["Authorization"] = "Bearer " + trimmed;
  }
  return headers;
}

function safeParseJson(resp) {
  if (!resp || typeof resp.text !== "string") return null;
  const trimmed = resp.text.trim();
  if (!trimmed || (trimmed[0] !== "{" && trimmed[0] !== "[")) return null;
  try {
    return JSON.parse(trimmed);
  } catch (_) {
    return null;
  }
}

function makeSafeSlug(rawTitle, fallbackId) {
  const cleaned = String(rawTitle || fallbackId || "episode")
    .replace(/[^A-Za-z0-9._-]+/g, "-")
    .replace(/^[-.]+|[-.]+$/g, "")
    .slice(0, 72);
  return cleaned || String(fallbackId || "episode");
}

async function ensureFolderExists(vault, folderPath) {
  const normalized = obsidian.normalizePath(String(folderPath || "").trim());
  if (!normalized || normalized === ".") return;
  const parts = normalized.split("/").filter(Boolean);
  let current = "";
  for (const part of parts) {
    current = current ? current + "/" + part : part;
    const existing = vault.getAbstractFileByPath(current);
    if (!existing) {
      await vault.createFolder(current);
    }
  }
}

async function upsertVaultMarkdownFile(vault, filePath, content, overwrite) {
  const normalized = obsidian.normalizePath(filePath);
  const existing = vault.getAbstractFileByPath(normalized);
  if (existing && existing instanceof obsidian.TFile) {
    if (!overwrite) {
      return { written: false, path: normalized };
    }
    await vault.modify(existing, content);
    return { written: true, path: normalized };
  }
  await vault.create(normalized, content);
  return { written: true, path: normalized };
}

class QueueEpisodeModal extends obsidian.Modal {
  constructor(app, plugin) {
    super(app);
    this.plugin = plugin;
  }

  onOpen() {
    const { contentEl } = this;
    contentEl.empty();
    contentEl.createEl("h3", { text: "Send podcast URL to PodLocal" });

    const urlWrap = contentEl.createDiv({ cls: "podlocal-modal-field" });
    urlWrap.createEl("label", { text: "Episode URL (Apple Podcasts, Xiaoyuzhou, Spotify, YouTube, RSS)" });
    const urlInput = urlWrap.createEl("input", {
      type: "url",
      placeholder: "https://www.xiaoyuzhoufm.com/episode/... or Apple Podcasts URL",
    });

    const llmWrap = contentEl.createDiv({ cls: "podlocal-modal-field" });
    llmWrap.createEl("label", { text: "Synthesis mode" });
    const llmSelect = llmWrap.createEl("select");
    llmSelect.createEl("option", { value: "auto", text: "Saved server LLM / local Ollama (auto)" });
    llmSelect.createEl("option", { value: "none", text: "Transcript only (skip LLM synthesis)" });

    contentEl.createDiv({
      cls: "podlocal-modal-hint",
      text: "Queues processing on your running PodLocal server. Run 'Sync processed episodes to vault' once complete.",
    });

    const actions = contentEl.createDiv({ cls: "podlocal-modal-actions" });
    const cancelBtn = actions.createEl("button", { text: "Cancel" });
    cancelBtn.addEventListener("click", () => this.close());

    const submitBtn = actions.createEl("button", { text: "Queue episode", cls: "mod-cta" });
    submitBtn.addEventListener("click", async () => {
      const url = urlInput.value.trim();
      if (!url) {
        new obsidian.Notice("Paste a podcast episode URL first.");
        return;
      }
      submitBtn.disabled = true;
      try {
        await this.plugin.queueEpisodeUrl(url, llmSelect.value);
        this.close();
      } catch (err) {
        submitBtn.disabled = false;
        new obsidian.Notice("PodLocal queue failed: " + (err && err.message ? err.message : String(err)));
      }
    });

    window.setTimeout(() => urlInput.focus(), 30);
  }

  onClose() {
    this.contentEl.empty();
  }
}

class AskLibraryModal extends obsidian.Modal {
  constructor(app, plugin, editor) {
    super(app);
    this.plugin = plugin;
    this.editor = editor;
  }

  onOpen() {
    const { contentEl } = this;
    contentEl.empty();
    contentEl.createEl("h3", { text: "Ask PodLocal podcast library" });

    const qWrap = contentEl.createDiv({ cls: "podlocal-modal-field" });
    qWrap.createEl("label", { text: "Question across your local podcast archive" });
    const qInput = qWrap.createEl("textarea", {
      placeholder: "e.g. What tradeoffs were mentioned about speaker diarization or KV cache memory?",
    });
    qInput.rows = 3;

    const modeWrap = contentEl.createDiv({ cls: "podlocal-modal-field" });
    modeWrap.createEl("label", { text: "Answer engine" });
    const modeSelect = modeWrap.createEl("select");
    modeSelect.createEl("option", { value: "auto", text: "Synthesized answer + [MM:SS] citations (server LLM)" });
    modeSelect.createEl("option", { value: "none", text: "Pure-local BM25 [MM:SS] transcript excerpts (zero LLM)" });
    modeSelect.value = this.plugin.settings.defaultAskLlmMode || "auto";

    const actions = contentEl.createDiv({ cls: "podlocal-modal-actions" });
    const cancelBtn = actions.createEl("button", { text: "Cancel" });
    cancelBtn.addEventListener("click", () => this.close());

    const askBtn = actions.createEl("button", { text: "Ask & insert at cursor", cls: "mod-cta" });
    askBtn.addEventListener("click", async () => {
      const question = qInput.value.trim();
      if (!question) {
        new obsidian.Notice("Enter a question first.");
        return;
      }
      askBtn.disabled = true;
      askBtn.textContent = "Querying...";
      try {
        const mdBlock = await this.plugin.askLibraryMarkdown(question, modeSelect.value);
        if (this.editor) {
          this.editor.replaceSelection(mdBlock);
          new obsidian.Notice("Inserted cited PodLocal answer into note.");
        }
        this.close();
      } catch (err) {
        askBtn.disabled = false;
        askBtn.textContent = "Ask & insert at cursor";
        new obsidian.Notice("PodLocal query failed: " + (err && err.message ? err.message : String(err)));
      }
    });

    window.setTimeout(() => qInput.focus(), 30);
  }

  onClose() {
    this.contentEl.empty();
  }
}

class PodLocalSettingTab extends obsidian.PluginSettingTab {
  constructor(app, plugin) {
    super(app, plugin);
    this.plugin = plugin;
  }

  display() {
    const { containerEl } = this;
    containerEl.empty();

    new obsidian.Setting(containerEl)
      .setName("PodLocal server URL")
      .setDesc("Local loopback (http://127.0.0.1:8765) or LAN / Tailscale companion server URL.")
      .addText((text) =>
        text
          .setPlaceholder("http://127.0.0.1:8765")
          .setValue(this.plugin.settings.serverUrl)
          .onChange(async (value) => {
            this.plugin.settings.serverUrl = cleanBaseUrl(value);
            await this.plugin.saveSettings();
          })
      );

    new obsidian.Setting(containerEl)
      .setName("Optional API bearer token")
      .setDesc("Required only when your PodLocal server runs with --api-token or PODLOCAL_API_TOKEN.")
      .addText((text) => {
        text.inputEl.type = "password";
        text
          .setPlaceholder("Leave empty for local loopback without token")
          .setValue(this.plugin.settings.apiToken)
          .onChange(async (value) => {
            this.plugin.settings.apiToken = value.trim();
            await this.plugin.saveSettings();
          });
      });

    new obsidian.Setting(containerEl)
      .setName("Test connection")
      .setDesc("Verify connectivity to your running PodLocal server.")
      .addButton((btn) =>
        btn.setButtonText("Test server").onClick(async () => {
          try {
            const info = await this.plugin.checkServerHealth();
            new obsidian.Notice("Connected to PodLocal server (" + (info.total || 0) + " episode(s) available).");
          } catch (err) {
            new obsidian.Notice("Connection failed: " + (err && err.message ? err.message : String(err)));
          }
        })
      );

    new obsidian.Setting(containerEl)
      .setName("Vault podcasts folder")
      .setDesc("Target folder inside this Obsidian vault where synced podcast notes are written.")
      .addText((text) =>
        text
          .setPlaceholder("Podcasts")
          .setValue(this.plugin.settings.vaultFolder)
          .onChange(async (value) => {
            this.plugin.settings.vaultFolder = value.trim() || "Podcasts";
            await this.plugin.saveSettings();
          })
      );

    new obsidian.Setting(containerEl)
      .setName("Split full transcript into companion note")
      .setDesc("Keep daily vault search focused on takeaways while linking the full [MM:SS] transcript in a subfolder.")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.splitTranscript).onChange(async (value) => {
          this.plugin.settings.splitTranscript = value;
          await this.plugin.saveSettings();
        })
      );

    new obsidian.Setting(containerEl)
      .setName("Transcript subfolder name")
      .setDesc("Subfolder inside your podcasts folder when split transcript mode is enabled (you can optionally add it to Obsidian Excluded files).")
      .addText((text) =>
        text
          .setPlaceholder("Transcripts")
          .setValue(this.plugin.settings.transcriptSubdir)
          .onChange(async (value) => {
            this.plugin.settings.transcriptSubdir = value.trim().replace(/[\\/]+/g, "") || "Transcripts";
            await this.plugin.saveSettings();
          })
      );

    new obsidian.Setting(containerEl)
      .setName("Skip built-in demo episodes")
      .setDesc("Sync only your own processed podcast episodes when demo mode is active on the server.")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.excludeDemoEpisodes).onChange(async (value) => {
          this.plugin.settings.excludeDemoEpisodes = value;
          await this.plugin.saveSettings();
        })
      );

    new obsidian.Setting(containerEl)
      .setName("Overwrite existing notes on sync")
      .setDesc("Off by default so manual edits inside existing vault notes are preserved.")
      .addToggle((toggle) =>
        toggle.setValue(this.plugin.settings.overwriteExisting).onChange(async (value) => {
          this.plugin.settings.overwriteExisting = value;
          await this.plugin.saveSettings();
        })
      );
  }
}

class PodLocalPlugin extends obsidian.Plugin {
  async onload() {
    await this.loadSettings();

    this.addRibbonIcon("podcast", "PodLocal: Sync episodes to vault", async () => {
      await this.syncEpisodesToVault();
    });

    this.addCommand({
      id: "sync-episodes-to-vault",
      name: "Sync processed episodes to vault",
      callback: async () => {
        await this.syncEpisodesToVault();
      },
    });

    this.addCommand({
      id: "queue-podcast-url",
      name: "Send podcast URL to queue",
      callback: () => {
        new QueueEpisodeModal(this.app, this).open();
      },
    });

    this.addCommand({
      id: "ask-library-insert-citations",
      name: "Ask podcast library and insert cited [MM:SS] answer",
      editorCallback: (editor) => {
        new AskLibraryModal(this.app, this, editor).open();
      },
    });

    this.addSettingTab(new PodLocalSettingTab(this.app, this));
  }

  async loadSettings() {
    this.settings = Object.assign({}, DEFAULT_SETTINGS, await this.loadData());
  }

  async saveSettings() {
    await this.saveData(this.settings);
  }

  async apiRequest(path, options) {
    const base = cleanBaseUrl(this.settings.serverUrl);
    const opts = options || {};
    const resp = await obsidian.requestUrl({
      url: base + path,
      method: opts.method || "GET",
      headers: buildAuthHeaders(this.settings.apiToken, opts.headers),
      body: opts.body,
      throw: false,
    });
    if (resp.status === 401) {
      throw new Error("HTTP 401 Unauthorized — check your API bearer token in PodLocal plugin settings.");
    }
    if (resp.status < 200 || resp.status >= 300) {
      const errObj = safeParseJson(resp);
      const msg = (errObj && errObj.error) || ("HTTP " + resp.status);
      throw new Error(msg);
    }
    return resp;
  }

  async checkServerHealth() {
    await this.apiRequest("/api/health");
    const epResp = await this.apiRequest("/api/episodes");
    return safeParseJson(epResp) || { total: 0 };
  }

  async queueEpisodeUrl(episodeUrl, llmMode) {
    const resp = await this.apiRequest("/api/jobs", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ url: episodeUrl, llm: llmMode || "auto" }),
    });
    const data = safeParseJson(resp) || {};
    new obsidian.Notice("Queued in PodLocal (job " + (data.job_id || "started") + ").");
    return data;
  }

  async askLibraryMarkdown(question, llmMode) {
    const resp = await this.apiRequest("/api/ask", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ question: question, llm: llmMode || "auto" }),
    });
    const data = safeParseJson(resp) || {};
    const lines = [];
    lines.push("> [!quote] PodLocal Library Q&A — " + question);
    const answerText = String(data.answer || "").trim();
    if (answerText) {
      for (const ln of answerText.split("\n")) {
        lines.push("> " + ln);
      }
    }
    const citations = Array.isArray(data.citations) ? data.citations : [];
    if (citations.length > 0) {
      lines.push(">");
      lines.push("> **Cited Moments:**");
      for (const c of citations.slice(0, 6)) {
        const epTitle = c.episode_title || c.episode_id || "Episode";
        const ts = c.time || "00:00";
        const spk = c.speaker ? " (" + c.speaker + ")" : "";
        const snip = String(c.snippet || "").replace(/\s+/g, " ").trim();
        lines.push("> - `[" + ts + "]` **" + epTitle + "**" + spk + " — " + snip);
      }
    }
    lines.push("");
    return lines.join("\n");
  }

  async syncEpisodesToVault() {
    let listData;
    try {
      const resp = await this.apiRequest("/api/episodes");
      listData = safeParseJson(resp) || {};
    } catch (err) {
      new obsidian.Notice("Cannot reach PodLocal server: " + (err && err.message ? err.message : String(err)));
      return;
    }

    const episodes = Array.isArray(listData.episodes) ? listData.episodes : [];
    const candidates = episodes.filter((ep) => {
      if (this.settings.excludeDemoEpisodes && ep.is_demo) return false;
      return Boolean(ep.episode_id);
    });

    if (candidates.length === 0) {
      new obsidian.Notice("No non-demo processed episodes found on PodLocal server (toggle 'Skip built-in demo episodes' in settings to test with demos).");
      return;
    }

    const baseFolder = String(this.settings.vaultFolder || "Podcasts").trim().replace(/^\/+|\/+$/g, "") || "Podcasts";
    await ensureFolderExists(this.app.vault, baseFolder);

    let importedCount = 0;
    let skippedCount = 0;
    let usedLegacySingleFallback = false;

    for (const ep of candidates) {
      const encId = encodeURIComponent(ep.episode_id);
      if (this.settings.splitTranscript) {
        const sub = String(this.settings.transcriptSubdir || "Transcripts").trim().replace(/[\\/]+/g, "") || "Transcripts";
        const expResp = await this.apiRequest(
          "/api/episodes/" + encId + "/export/obsidian?split=1&inline=1&transcript_dir=" + encodeURIComponent(sub),
          { headers: { Accept: "application/json, text/markdown" } }
        );
        const bundle = safeParseJson(expResp);
        if (bundle && typeof bundle.note_markdown === "string") {
          const noteName = bundle.note_filename || (makeSafeSlug(ep.title, ep.episode_id) + ".md");
          const noteRes = await upsertVaultMarkdownFile(
            this.app.vault,
            baseFolder + "/" + noteName,
            bundle.note_markdown,
            this.settings.overwriteExisting
          );
          if (bundle.transcript_markdown && bundle.transcript_filename) {
            const trSub = bundle.transcript_subdir || sub;
            await ensureFolderExists(this.app.vault, baseFolder + "/" + trSub);
            await upsertVaultMarkdownFile(
              this.app.vault,
              baseFolder + "/" + trSub + "/" + bundle.transcript_filename,
              String(bundle.transcript_markdown),
              this.settings.overwriteExisting
            );
          }
          if (noteRes.written) importedCount += 1;
          else skippedCount += 1;
        } else if (typeof expResp.text === "string" && expResp.text.trim()) {
          // Graceful fallback when connected to a v0.6.1 server that ignores ?split=1 and returns single-file Markdown
          usedLegacySingleFallback = true;
          const slug = makeSafeSlug(ep.title, ep.episode_id);
          const noteRes = await upsertVaultMarkdownFile(
            this.app.vault,
            baseFolder + "/" + slug + ".md",
            expResp.text,
            this.settings.overwriteExisting
          );
          if (noteRes.written) importedCount += 1;
          else skippedCount += 1;
        }
      } else {
        const rawResp = await this.apiRequest("/api/episodes/" + encId + "/export/obsidian?inline=1", {
          headers: { Accept: "text/markdown" },
        });
        const slug = makeSafeSlug(ep.title, ep.episode_id);
        const noteRes = await upsertVaultMarkdownFile(
          this.app.vault,
          baseFolder + "/" + slug + ".md",
          String(rawResp.text || ""),
          this.settings.overwriteExisting
        );
        if (noteRes.written) importedCount += 1;
        else skippedCount += 1;
      }
    }

    const fallbackSuffix = usedLegacySingleFallback
      ? " (Server returned single-file export; dual-note split requires a newer PodLocal server)."
      : ".";
    new obsidian.Notice(
      "PodLocal sync finished: " +
        importedCount +
        " note(s) written" +
        (skippedCount ? ", " + skippedCount + " existing skipped" : "") +
        fallbackSuffix
    );
  }
}

module.exports = PodLocalPlugin;
