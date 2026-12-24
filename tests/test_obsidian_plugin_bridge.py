"""Integration tests for the Obsidian bridge plugin & dual-note HTTP export endpoint."""

from __future__ import annotations

import http.client
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import unittest

from podcast_pipeline.web.demo_data import DEMO_EPISODE_ID
from podcast_pipeline.web.server import create_server

REPO_ROOT = Path(__file__).resolve().parents[1]
PLUGIN_DIR = REPO_ROOT / "integrations" / "obsidian-podlocal"


class ObsidianPluginBridgeTests(unittest.TestCase):
    def test_plugin_manifest_and_js_syntax(self) -> None:
        manifest_path = PLUGIN_DIR / "manifest.json"
        versions_path = PLUGIN_DIR / "versions.json"
        main_js_path = PLUGIN_DIR / "main.js"
        styles_path = PLUGIN_DIR / "styles.css"

        self.assertTrue(manifest_path.is_file())
        self.assertTrue(versions_path.is_file())
        self.assertTrue(main_js_path.is_file())
        self.assertTrue(styles_path.is_file())

        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["id"], "podlocal-bridge")
        self.assertEqual(manifest["name"], "PodLocal")
        self.assertFalse(manifest["isDesktopOnly"])
        self.assertLessEqual(len(manifest["description"]), 250)

        versions = json.loads(versions_path.read_text(encoding="utf-8"))
        self.assertIn(manifest["version"], versions)
        self.assertEqual(versions[manifest["version"]], manifest["minAppVersion"])

        jsc = Path("/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc")
        node = shutil.which("node") or "/opt/homebrew/bin/node"
        if Path(node).is_file():
            proc = subprocess.run([str(node), "--check", str(main_js_path)], capture_output=True, text=True)
            self.assertEqual(proc.returncode, 0, proc.stderr)
        elif jsc.is_file():
            proc = subprocess.run(
                [str(jsc), "-e", f'new Function(readFile({json.dumps(str(main_js_path))}));'],
                capture_output=True,
                text=True,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_obsidian_split_export_http_endpoint_and_path_sanitization(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            token = "obs" * 3
            srv = create_server(episodes_dir=td, host="127.0.0.1", port=0, demo=True, quiet=True, api_token=token)
            th = threading.Thread(target=srv.serve_forever, daemon=True)
            th.start()
            try:
                host, port = srv.server_address[:2]

                # 1. Requires Bearer auth when api_token is configured
                conn = http.client.HTTPConnection(host, port, timeout=5)
                conn.request("GET", f"/api/episodes/{DEMO_EPISODE_ID}/export/obsidian?split=1")
                r_unauth = conn.getresponse()
                r_unauth.read()
                self.assertEqual(r_unauth.status, 401)
                conn.close()

                # 2. Dual-note split export with malicious transcript_dir sanitizes traversal
                conn = http.client.HTTPConnection(host, port, timeout=5)
                conn.request(
                    "GET",
                    f"/api/episodes/{DEMO_EPISODE_ID}/export/obsidian?split=1&transcript_dir=../../RawTurns",
                    headers={"Authorization": f"Bearer {token}"},
                )
                r_ok = conn.getresponse()
                payload = json.loads(r_ok.read().decode("utf-8"))
                conn.close()

                self.assertEqual(r_ok.status, 200)
                self.assertEqual(payload["episode_id"], DEMO_EPISODE_ID)
                self.assertNotIn("..", payload["transcript_subdir"])
                self.assertNotIn("/", payload["transcript_subdir"])
                self.assertTrue(payload["note_filename"].endswith(".md"))
                self.assertTrue(payload["transcript_filename"].endswith("-transcript.md"))
                self.assertIn(f"[[{payload['transcript_subdir']}/", payload["note_markdown"])
                self.assertIn("type: podcast-transcript", payload["transcript_markdown"])
            finally:
                srv.shutdown()
                srv.server_close()

    def test_plugin_runtime_dual_note_and_v061_single_file_fallback(self) -> None:
        node = shutil.which("node") or "/opt/homebrew/bin/node"
        if not Path(node).is_file():
            self.skipTest("node binary not available for CommonJS plugin runtime mock")

        harness = f"""
const assert = require("assert");
const Module = require("module");
const notices = [];
class TFile {{ constructor(path) {{ this.path = path; }} }}
class Plugin {{
  constructor(app) {{ this.app = app; this._data = {{}}; }}
  async loadData() {{ return this._data; }}
  async saveData(d) {{ this._data = d; }}
  addRibbonIcon() {{}}
  addCommand() {{}}
  addSettingTab() {{}}
}}
class Modal {{ constructor(app) {{ this.app = app; this.contentEl = {{ empty() {{}} }}; }} }}
class PluginSettingTab {{ constructor(app, plugin) {{ this.app = app; this.plugin = plugin; }} }}
class Setting {{ setName() {{ return this; }} setDesc() {{ return this; }} addText() {{ return this; }} addToggle() {{ return this; }} addButton() {{ return this; }} }}

let mockHandler = null;
const mockObsidian = {{
  Plugin, Modal, PluginSettingTab, Setting, TFile,
  Notice: function(msg) {{ notices.push(msg); }},
  normalizePath: (p) => String(p).replace(/\\\\+/g, "/").replace(/\\/+/g, "/").replace(/^\\/|\\/$/g, ""),
  requestUrl: async (opts) => mockHandler(opts),
}};

const origLoad = Module._load;
Module._load = function(req, parent, isMain) {{
  if (req === "obsidian") return mockObsidian;
  return origLoad.apply(this, arguments);
}};

const PodLocalPlugin = require({json.dumps(str(PLUGIN_DIR / "main.js"))});

function makeVault() {{
  const files = new Map();
  const folders = new Set();
  return {{
    files,
    getAbstractFileByPath(p) {{
      if (files.has(p)) return new TFile(p);
      if (folders.has(p)) return {{ path: p }};
      return null;
    }},
    async createFolder(p) {{ folders.add(p); }},
    async create(p, content) {{ files.set(p, content); }},
    async modify(f, content) {{ files.set(f.path, content); }},
  }};
}}

(async () => {{
  // Case A: Legacy v0.6.1 server returning raw Markdown (where resp.json getter throws SyntaxError!)
  const vaultLegacy = makeVault();
  const pluginLegacy = new PodLocalPlugin({{ vault: vaultLegacy }});
  await pluginLegacy.loadSettings();
  mockHandler = async (opts) => {{
    if (opts.url.endsWith("/api/episodes")) {{
      const txt = JSON.stringify({{ episodes: [{{ episode_id: "ep1", title: "Legacy Ep", is_demo: false }}] }});
      return {{ status: 200, text: txt, get json() {{ return JSON.parse(txt); }} }};
    }}
    const md = "---\\ntitle: Legacy Ep\\n---\\n# Legacy Single File\\n";
    return {{
      status: 200,
      text: md,
      get json() {{ return JSON.parse(md); }}, // Throws SyntaxError if touched!
    }};
  }};
  await pluginLegacy.syncEpisodesToVault();
  assert.strictEqual(vaultLegacy.files.get("Podcasts/Legacy-Ep.md").includes("# Legacy Single File"), true);
  assert.strictEqual(notices[notices.length - 1].includes("single-file export"), true);

  // Case B: Updated main server returning dual-note split JSON bundle
  const vaultDual = makeVault();
  const pluginDual = new PodLocalPlugin({{ vault: vaultDual }});
  await pluginDual.loadSettings();
  mockHandler = async (opts) => {{
    if (opts.url.endsWith("/api/episodes")) {{
      const txt = JSON.stringify({{ episodes: [{{ episode_id: "ep2", title: "Split Ep", is_demo: false }}] }});
      return {{ status: 200, text: txt, get json() {{ return JSON.parse(txt); }} }};
    }}
    const txt = JSON.stringify({{
      slug: "Split-Ep",
      note_filename: "Split-Ep.md",
      note_markdown: "# Summary Note\\n[[Transcripts/Split-Ep-transcript]]\\n",
      transcript_subdir: "Transcripts",
      transcript_filename: "Split-Ep-transcript.md",
      transcript_markdown: "# Full Transcript\\n",
    }});
    return {{ status: 200, text: txt, get json() {{ return JSON.parse(txt); }} }};
  }};
  await pluginDual.syncEpisodesToVault();
  assert.strictEqual(vaultDual.files.has("Podcasts/Split-Ep.md"), true);
  assert.strictEqual(vaultDual.files.has("Podcasts/Transcripts/Split-Ep-transcript.md"), true);
}})().catch((e) => {{ console.error(e); process.exit(1); }});
"""
        proc = subprocess.run([str(node), "-e", harness], capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)


if __name__ == "__main__":
    unittest.main()
