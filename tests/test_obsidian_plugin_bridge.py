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


if __name__ == "__main__":
    unittest.main()
