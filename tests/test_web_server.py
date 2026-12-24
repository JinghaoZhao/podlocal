"""Offline unit & integration tests for PodLocal Web Server (`podcast_pipeline.web`)."""

from __future__ import annotations

import http.client
import json
import os
from pathlib import Path
import tempfile
import threading
import unittest
from unittest import mock
from urllib.parse import quote

from podcast_pipeline.web import DEMO_EPISODE_ID, create_server, export_static_demo
from podcast_pipeline.web.demo_data import DEMO_ZH_EPISODE_ID, get_demo_audio_bytes


class WebServerTestCase(unittest.TestCase):
    """Spin up a real ThreadingHTTPServer on an ephemeral port and test all API endpoints."""

    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory()
        self.episodes_dir = Path(self.tmpdir.name) / "episodes"
        self.episodes_dir.mkdir(parents=True, exist_ok=True)
        self.server = create_server(
            episodes_dir=self.episodes_dir,
            host="127.0.0.1",
            port=0,
            demo=True,
            quiet=True,
        )
        self.host, self.port = self.server.server_address[:2]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2.0)
        self.tmpdir.cleanup()

    def _request(
        self,
        method: str,
        path: str,
        *,
        headers: dict[str, str] | None = None,
        body: bytes | None = None,
    ) -> tuple[int, dict[str, str], bytes]:
        conn = http.client.http.client.HTTPConnection(self.host, self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            data = resp.read()
            hdrs = {k.lower(): v for k, v in resp.getheaders()}
            return resp.status, hdrs, data
        finally:
            conn.close()

    def test_root_and_static_assets(self) -> None:
        status, hdrs, body = self._request("GET", "/")
        self.assertEqual(status, 200)
        self.assertIn("text/html", hdrs.get("content-type", ""))
        self.assertEqual(hdrs.get("x-content-type-options"), "nosniff")
        self.assertIn(b"PodLocal", body)
        self.assertIn(b"bookmarklet-link", body)
        self.assertIn(b"Send to PodLocal", body)
        self.assertIn(b"/?add=", body)

        for asset, expected_ct in (
            ("/static/styles.css", "text/css"),
            ("/static/app.js", "application/javascript"),
            ("/static/manifest.json", "application/json"),
            ("/static/icon.svg", "image/svg+xml"),
        ):
            st, h, b = self._request("GET", asset)
            self.assertEqual(st, 200)
            self.assertIn(expected_ct, h.get("content-type", ""))
            self.assertGreater(len(b), 100)

    def test_health_and_demo_episodes_list(self) -> None:
        st, _, body = self._request("GET", "/api/health")
        self.assertEqual(st, 200)
        health = json.loads(body)
        self.assertEqual(health["status"], "ok")
        self.assertTrue(health["demo"])

        st, _, body = self._request("GET", "/api/episodes")
        self.assertEqual(st, 200)
        data = json.loads(body)
        self.assertTrue(data["demo_mode"])
        ids = [ep["episode_id"] for ep in data["episodes"]]
        self.assertIn(DEMO_EPISODE_ID, ids)
        self.assertIn(DEMO_ZH_EPISODE_ID, ids)
        first = data["episodes"][0]
        self.assertEqual(first["episode_id"], DEMO_EPISODE_ID)
        self.assertTrue(first["is_bilingual"])
        self.assertTrue(first["has_audio"])
        self.assertEqual(first["status"], "synthesized")

    def test_demo_episode_detail_structure(self) -> None:
        st, _, body = self._request("GET", f"/api/episodes/{DEMO_EPISODE_ID}")
        self.assertEqual(st, 200)
        payload = json.loads(body)
        self.assertEqual(payload["episode_id"], DEMO_EPISODE_ID)
        self.assertTrue(payload["is_demo"])
        self.assertTrue(payload["has_audio"])
        notes = payload["notes"]
        self.assertTrue(notes["is_bilingual"])
        self.assertTrue(notes["summary"]["text"])
        self.assertTrue(notes["summary"]["translation"])
        self.assertGreaterEqual(len(notes["takeaways"]), 8)
        self.assertGreaterEqual(len(notes["qas"]), 6)
        self.assertGreaterEqual(len(notes["keywords"]), 8)
        self.assertGreaterEqual(len(notes["highlights"]), 5)
        self.assertEqual(len(notes["mindmap"]), 3)
        self.assertEqual(len(notes["chapters"]), 4)
        self.assertIn("obsidian", payload["available_exports"])

    def test_audio_streaming_and_http_range_206(self) -> None:
        expected = get_demo_audio_bytes(DEMO_EPISODE_ID)
        total = len(expected)
        self.assertGreater(total, 4096)
        self.assertTrue(expected.startswith(b"RIFF"))

        # Full GET
        st, hdrs, body = self._request("GET", f"/api/episodes/{DEMO_EPISODE_ID}/audio")
        self.assertEqual(st, 200)
        self.assertEqual(hdrs.get("accept-ranges"), "bytes")
        self.assertIn("audio/wav", hdrs.get("content-type", ""))
        self.assertEqual(len(body), total)

        # HEAD
        st, hdrs, body = self._request("HEAD", f"/api/episodes/{DEMO_EPISODE_ID}/audio")
        self.assertEqual(st, 200)
        self.assertEqual(int(hdrs["content-length"]), total)
        self.assertEqual(body, b"")

        # Partial Range 206
        st, hdrs, body = self._request(
            "GET",
            f"/api/episodes/{DEMO_EPISODE_ID}/audio",
            headers={"Range": "bytes=0-1023"},
        )
        self.assertEqual(st, 206)
        self.assertEqual(hdrs.get("content-range"), f"bytes 0-1023/{total}")
        self.assertEqual(len(body), 1024)
        self.assertEqual(body, expected[:1024])

        # Open-ended Range 206
        st, hdrs, body = self._request(
            "GET",
            f"/api/episodes/{DEMO_EPISODE_ID}/audio",
            headers={"Range": f"bytes={total - 256}-"},
        )
        self.assertEqual(st, 206)
        self.assertEqual(len(body), 256)
        self.assertEqual(body, expected[-256:])

        # Out-of-bounds Range 416
        st, hdrs, _ = self._request(
            "GET",
            f"/api/episodes/{DEMO_EPISODE_ID}/audio",
            headers={"Range": f"bytes={total + 100}-{total + 200}"},
        )
        self.assertEqual(st, 416)
        self.assertEqual(hdrs.get("content-range"), f"bytes */{total}")

    def test_exports_all_formats(self) -> None:
        checks = {
            "obsidian": ("text/markdown", b"---"),
            "notion": ("text/markdown", b"## Summary"),
            "markdown": ("text/markdown", b"## Summary"),
            "logseq": ("text/markdown", b"title::"),
            "tana": ("text/plain", b"%%tana%%"),
            "anki": ("text/tab-separated-values", b"#separator:tab"),
            "readwise-csv": ("text/csv", b"Highlight,Title,Author"),
            "srt": ("application/x-subrip", b"-->"),
            "vtt": ("text/vtt", b"WEBVTT"),
            "html": ("text/html", b"<!DOCTYPE html>"),
            "json": ("application/json", b'"is_bilingual"'),
        }
        for fmt, (expected_ct, marker) in checks.items():
            st, hdrs, body = self._request("GET", f"/api/episodes/{DEMO_EPISODE_ID}/export/{fmt}")
            self.assertEqual(st, 200, f"Export {fmt} failed")
            self.assertIn(expected_ct, hdrs.get("content-type", ""))
            self.assertIn("attachment; filename=", hdrs.get("content-disposition", ""))
            self.assertIn(marker.lower(), body.lower(), f"Missing marker in {fmt}")

        # Inline query param omits Content-Disposition attachment
        st, hdrs, _ = self._request("GET", f"/api/episodes/{DEMO_EPISODE_ID}/export/obsidian?inline=1")
        self.assertEqual(st, 200)
        self.assertNotIn("content-disposition", hdrs)

        # Unsupported export format -> 400
        st, _, _ = self._request("GET", f"/api/episodes/{DEMO_EPISODE_ID}/export/pdf")
        self.assertEqual(st, 400)

    def test_global_full_text_search(self) -> None:
        # English search
        st, _, body = self._request("GET", "/api/search?q=CoreML")
        self.assertEqual(st, 200)
        data = json.loads(body)
        self.assertGreater(data["total_hits"], 0)
        self.assertTrue(any(r["episode_id"] == DEMO_EPISODE_ID for r in data["results"]))

        # Chinese cross-episode search
        st, _, body = self._request("GET", f"/api/search?q={quote('Obsidian')}")
        self.assertEqual(st, 200)
        data = json.loads(body)
        found_ids = {r["episode_id"] for r in data["results"]}
        self.assertIn(DEMO_EPISODE_ID, found_ids)
        self.assertIn(DEMO_ZH_EPISODE_ID, found_ids)

    def test_transcript_only_disk_episode_and_audio_range(self) -> None:
        ep_id = "stage2_only_ep01"
        ep_dir = self.episodes_dir / ep_id
        ep_dir.mkdir(parents=True)
        (ep_dir / "metadata.json").write_text(
            json.dumps(
                {
                    "episode_id": ep_id,
                    "source_platform": "local",
                    "podcast": {"title": "Test Show"},
                    "episode": {"title": "Stage 2 Only Episode", "duration_seconds": 95},
                }
            ),
            encoding="utf-8",
        )
        (ep_dir / "transcript_raw.json").write_text(
            json.dumps(
                {
                    "episode_id": ep_id,
                    "duration_seconds": 95.0,
                    "turns": [
                        {"index": 1, "start": 2.0, "end": 18.5, "time": "00:02", "speaker": "Speaker 1", "text": "Testing Stage 2 fallback."},
                        {"index": 2, "start": 19.0, "end": 42.0, "time": "00:19", "speaker": "Speaker 2", "text": "Interactive transcript still works!"},
                    ],
                }
            ),
            encoding="utf-8",
        )
        wav_bytes = get_demo_audio_bytes(DEMO_EPISODE_ID)[:8192]
        (ep_dir / "audio.wav").write_bytes(wav_bytes)

        st, _, body = self._request("GET", f"/api/episodes/{ep_id}")
        self.assertEqual(st, 200)
        ep = json.loads(body)
        self.assertEqual(ep["status"], "transcribed")
        self.assertTrue(ep["has_audio"])
        self.assertEqual(len(ep["notes"]["chapters"]), 1)
        self.assertEqual(len(ep["notes"]["chapters"][0]["turns"]), 2)

        # Range request against local disk audio
        st, hdrs, chunk = self._request(
            "GET", f"/api/episodes/{ep_id}/audio", headers={"Range": "bytes=100-299"}
        )
        self.assertEqual(st, 206)
        self.assertEqual(len(chunk), 200)
        self.assertEqual(chunk, wav_bytes[100:300])

    def test_path_traversal_and_input_validation(self) -> None:
        bad_paths = [
            "/api/episodes/..",
            "/api/episodes/..%2Fpyproject.toml",
            "/api/episodes/../../etc/passwd",
            "/api/episodes/bad..id",
            "/api/episodes/.hidden",
            "/static/../server.py",
            "/static/%2e%2e/server.py",
        ]
        for path in bad_paths:
            st, _, _ = self._request("GET", path)
            self.assertIn(st, (400, 404), f"Expected 400/404 for {path}, got {st}")

        # Missing episode -> 404
        st, _, _ = self._request("GET", "/api/episodes/nonexistent_episode_999")
        self.assertEqual(st, 404)

        # POST /api/jobs validation
        for bad_payload in (
            b"{}",
            b'{"url": "javascript:alert(1)"}',
            b'{"url": "https://example.com/a.mp3", "backend": "invalid"}',
            b"not-json",
        ):
            st, _, _ = self._request(
                "POST",
                "/api/jobs",
                headers={"Content-Type": "application/json", "Content-Length": str(len(bad_payload))},
                body=bad_payload,
            )
            self.assertEqual(st, 400)

        st, _, _ = self._request("GET", "/api/jobs/doesnotexist")
        self.assertEqual(st, 404)

    def test_export_static_demo_bundle(self) -> None:
        out_dir = Path(self.tmpdir.name) / "static_demo"
        result = export_static_demo(out_dir)
        self.assertEqual(result, out_dir.resolve())
        self.assertTrue((out_dir / "index.html").is_file())
        self.assertTrue((out_dir / "styles.css").is_file())
        self.assertTrue((out_dir / "app.js").is_file())
        self.assertTrue((out_dir / ".nojekyll").is_file())
        self.assertTrue((out_dir / "data" / "episodes.json").is_file())
        self.assertTrue((out_dir / "data" / "episodes" / f"{DEMO_EPISODE_ID}.json").is_file())
        self.assertTrue((out_dir / "data" / "audio" / f"{DEMO_EPISODE_ID}.wav").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-obsidian.md").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-srt.srt").is_file())
        index_html = (out_dir / "index.html").read_text(encoding="utf-8")
        self.assertIn("PODLOCAL_STATIC_MODE = true", index_html)
        self.assertIn('href="./styles.css"', index_html)
        self.assertIn("ask-drawer", index_html)
        self.assertIn("bookmarklet-link", index_html)
        self.assertIn("Send to PodLocal", index_html)
        self.assertIn("settings-modal-backdrop", index_html)
        self.assertIn("discover-panel", index_html)
        self.assertTrue((out_dir / "manifest.json").is_file())
        self.assertTrue((out_dir / "icon.svg").is_file())
        self.assertTrue((out_dir / "data" / "settings_presets.json").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-anki.tsv").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-logseq.md").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-readwise-csv.csv").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-tana.txt").is_file())
        self.assertTrue((out_dir / "data" / "exports" / f"{DEMO_EPISODE_ID}-markdown.md").is_file())
        presets_doc = json.loads((out_dir / "data" / "settings_presets.json").read_text(encoding="utf-8"))
        self.assertEqual(len(presets_doc.get("presets", [])), 13)
        self.assertGreaterEqual(len(presets_doc.get("target_languages", [])), 9)
        app_js = (out_dir / "app.js").read_text(encoding="utf-8")
        self.assertIn("askEpisodeStatic", app_js)
        self.assertIn("handleAddQueryParam", app_js)
        self.assertIn("openSettingsModal", app_js)

    def test_settings_api_endpoints_and_key_masking(self) -> None:
        cfg_file = Path(self.tmpdir.name) / "test_config.json"
        with mock.patch.dict(os.environ, {"PODLOCAL_CONFIG_PATH": str(cfg_file)}):
            # GET /api/settings
            st, _, raw = self._request("GET", "/api/settings")
            self.assertEqual(st, 200)
            cfg = json.loads(raw)
            self.assertIn("presets", cfg)
            self.assertIn("target_languages", cfg)
            self.assertGreaterEqual(len(cfg["presets"]), 8)

            # POST /api/settings saves key & target language, masks secret in response
            sample_web_val = "w" * 10
            save_body = json.dumps(
                {
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "api_key": sample_web_val,
                    "target_language": "ja",
                }
            ).encode("utf-8")
            st, _, raw = self._request(
                "POST",
                "/api/settings",
                headers={"Content-Type": "application/json", "Content-Length": str(len(save_body))},
                body=save_body,
            )
            self.assertEqual(st, 200)
            self.assertNotIn(sample_web_val.encode("utf-8"), raw)
            updated = json.loads(raw)
            self.assertEqual(updated["llm"]["provider"], "gemini")
            self.assertTrue(updated["llm"]["has_api_key"])
            self.assertEqual(updated["target_language"], "ja")

            # Invalid provider -> 400
            bad_body = json.dumps({"provider": "unknown_provider_xyz"}).encode("utf-8")
            st, _, _ = self._request(
                "POST",
                "/api/settings",
                headers={"Content-Type": "application/json", "Content-Length": str(len(bad_body))},
                body=bad_body,
            )
            self.assertEqual(st, 400)

            # POST /api/settings/test (mocked connectivity probe)
            test_body = json.dumps({"provider": "gemini", "model": "gemini-3.8-flash"}).encode("utf-8")
            with mock.patch(
                "podcast_pipeline.config_store.test_llm_connection",
                return_value={
                    "ok": True,
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "latency_ms": 42,
                    "message": "Connected to Gemini",
                },
            ) as mocked_test:
                st, _, raw = self._request(
                    "POST",
                    "/api/settings/test",
                    headers={"Content-Type": "application/json", "Content-Length": str(len(test_body))},
                    body=test_body,
                )
                self.assertEqual(st, 200)
                probe = json.loads(raw)
                self.assertTrue(probe["ok"])
                self.assertEqual(probe["latency_ms"], 42)
                mocked_test.assert_called_once()

            # Missing provider on test -> 400
            st, _, _ = self._request(
                "POST",
                "/api/settings/test",
                headers={"Content-Type": "application/json", "Content-Length": "2"},
                body=b"{}",
            )
            self.assertEqual(st, 400)

    def test_podcast_discovery_and_ssrf_protection(self) -> None:
        # Empty search query -> 400
        st, _, _ = self._request("GET", "/api/podcasts/search?q=")
        self.assertEqual(st, 400)

        # Mocked search results
        fake_shows = [
            {
                "title": "Lex Fridman Podcast",
                "author": "Lex Fridman",
                "feed_url": "https://lexfridman.com/feed/podcast/",
                "artwork_url": "https://example.com/lex.jpg",
                "track_count": 450,
                "genres": ["Technology"],
                "country": "us",
            }
        ]
        with mock.patch("podcast_pipeline.feeds.search_podcasts", return_value=fake_shows):
            st, _, raw = self._request("GET", "/api/podcasts/search?q=Lex+Fridman&country=us")
            self.assertEqual(st, 200)
            data = json.loads(raw)
            self.assertEqual(data["total"], 1)
            self.assertEqual(data["results"][0]["title"], "Lex Fridman Podcast")

        # SSRF protection: reject localhost / private IP / file:// on /api/podcasts/episodes
        for bad_url in (
            "http://127.0.0.1:8765/api/settings",
            "http://localhost/feed.xml",
            "http://169.254.169.254/latest/meta-data/",
            "file:///etc/passwd",
        ):
            st, _, _ = self._request("GET", f"/api/podcasts/episodes?feed_url={quote(bad_url, safe='')}")
            self.assertEqual(st, 400, f"Expected 400 SSRF block for {bad_url}, got {st}")

        # Mocked valid public feed preview
        fake_preview = {
            "feed_url": "https://example.com/podcast.xml",
            "title": "Example Cast",
            "artwork_url": "",
            "description": "Test show",
            "total_in_feed": 1,
            "episodes": [
                {
                    "title": "Ep 1",
                    "audio_url": "https://example.com/ep1.mp3",
                    "published": "2026-12-01",
                    "duration": "45:00",
                    "summary": "Intro episode",
                    "guid": "ep-1",
                    "link": "https://example.com/ep1",
                    "episode_index": 0,
                }
            ],
        }
        with mock.patch("podcast_pipeline.feeds.validate_public_feed_url", return_value="https://example.com/podcast.xml"), \
             mock.patch("podcast_pipeline.feeds.preview_feed_episodes", return_value=fake_preview):
            st, _, raw = self._request(
                "GET", f"/api/podcasts/episodes?feed_url={quote('https://example.com/podcast.xml', safe='')}"
            )
            self.assertEqual(st, 200)
            preview = json.loads(raw)
            self.assertEqual(preview["title"], "Example Cast")
            self.assertEqual(len(preview["episodes"]), 1)

    def test_ask_episode_endpoint_and_validation(self) -> None:
        # Valid English grounded question
        body = json.dumps(
            {"question": "Why Senko instead of HuggingFace Pyannote?", "llm": "none"}
        ).encode("utf-8")
        st, _, raw = self._request(
            "POST",
            f"/api/episodes/{DEMO_EPISODE_ID}/ask",
            headers={"Content-Type": "application/json", "Content-Length": str(len(body))},
            body=body,
        )
        self.assertEqual(st, 200)
        res = json.loads(raw)
        self.assertEqual(res["mode"], "grounded")
        self.assertTrue(res["answer"])
        self.assertGreater(len(res["citations"]), 0)
        first_cite = res["citations"][0]
        self.assertIn("time", first_cite)
        self.assertIn("start", first_cite)
        self.assertIn("snippet", first_cite)

        # Valid Chinese grounded question
        zh_body = json.dumps(
            {"question": "CoreML Senko 如何免去 HuggingFace Token？", "llm": "none"}
        ).encode("utf-8")
        st, _, raw = self._request(
            "POST",
            f"/api/episodes/{DEMO_EPISODE_ID}/ask",
            headers={"Content-Type": "application/json", "Content-Length": str(len(zh_body))},
            body=zh_body,
        )
        self.assertEqual(st, 200)
        zh_res = json.loads(raw)
        self.assertGreater(len(zh_res["citations"]), 0)

        # Empty question -> 400
        empty_body = json.dumps({"question": "   "}).encode("utf-8")
        st, _, _ = self._request(
            "POST",
            f"/api/episodes/{DEMO_EPISODE_ID}/ask",
            headers={"Content-Type": "application/json", "Content-Length": str(len(empty_body))},
            body=empty_body,
        )
        self.assertEqual(st, 400)

        # Missing episode -> 404
        st, _, _ = self._request(
            "POST",
            "/api/episodes/nonexistent_ep_123/ask",
            headers={"Content-Type": "application/json", "Content-Length": str(len(body))},
            body=body,
        )
        self.assertEqual(st, 404)

        # Path traversal -> 400
        st, _, _ = self._request(
            "POST",
            "/api/episodes/..%2Fpyproject.toml/ask",
            headers={"Content-Type": "application/json", "Content-Length": str(len(body))},
            body=body,
        )
        self.assertEqual(st, 400)

    def test_feeds_and_opml_endpoints(self) -> None:
        # Initially empty
        st, _, raw = self._request("GET", "/api/feeds")
        self.assertEqual(st, 200)
        self.assertEqual(json.loads(raw)["total"], 0)

        # Add single RSS feed
        add_body = json.dumps({"url": "https://example.com/show1.xml", "title": "Show One"}).encode("utf-8")
        st, _, raw = self._request(
            "POST",
            "/api/feeds",
            headers={"Content-Type": "application/json", "Content-Length": str(len(add_body))},
            body=add_body,
        )
        self.assertEqual(st, 201)
        added_resp = json.loads(raw)
        feed_id = added_resp["feed"]["id"]
        self.assertEqual(len(added_resp["feeds"]), 1)

        # Import OPML with 1 duplicate + 1 new feed
        opml_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<opml version="2.0"><body>'
            '<outline text="Show One" xmlUrl="https://example.com/show1.xml" />'
            '<outline text="Show Two" xmlUrl="https://example.com/show2.xml" />'
            "</body></opml>"
        )
        opml_body = json.dumps({"opml": opml_xml}).encode("utf-8")
        st, _, raw = self._request(
            "POST",
            "/api/feeds",
            headers={"Content-Type": "application/json", "Content-Length": str(len(opml_body))},
            body=opml_body,
        )
        self.assertEqual(st, 201)
        opml_resp = json.loads(raw)
        self.assertEqual(len(opml_resp["added"]), 1)
        self.assertGreaterEqual(opml_resp["skipped"], 1)
        self.assertEqual(len(opml_resp["feeds"]), 2)

        # Reject bad scheme / invalid OPML
        bad_feed = json.dumps({"url": "javascript:alert(1)"}).encode("utf-8")
        st, _, _ = self._request(
            "POST",
            "/api/feeds",
            headers={"Content-Type": "application/json", "Content-Length": str(len(bad_feed))},
            body=bad_feed,
        )
        self.assertEqual(st, 400)

        # Delete feed
        st, _, raw = self._request("DELETE", f"/api/feeds/{feed_id}")
        self.assertEqual(st, 200)
        self.assertEqual(len(json.loads(raw)["feeds"]), 1)

        # Deleting missing feed -> 404
        st, _, _ = self._request("DELETE", "/api/feeds/does_not_exist_99")
        self.assertEqual(st, 404)

    def test_optional_bearer_and_basic_auth_protection(self) -> None:
        import base64 as _b64
        from podcast_pipeline.web.server import create_server

        guard_val = "b" * 6
        srv = create_server(episodes_dir=self.tmpdir.name, host="127.0.0.1", port=0, demo=True, quiet=True, api_token=guard_val)
        th = threading.Thread(target=srv.serve_forever, daemon=True)
        th.start()
        try:
            host, port = srv.server_address[:2]
            # 1. Unauthenticated API call -> 401 with Bearer challenge
            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/api/health", headers={"Accept": "application/json"})
            r1 = conn.getresponse()
            r1.read()
            self.assertEqual(r1.status, 401)
            self.assertIn("Bearer", r1.getheader("WWW-Authenticate") or "")
            conn.close()

            # 2. Unauthenticated HTML browser navigation -> 401 with Basic challenge
            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/", headers={"Accept": "text/html"})
            r2 = conn.getresponse()
            r2.read()
            self.assertEqual(r2.status, 401)
            self.assertIn("Basic", r2.getheader("WWW-Authenticate") or "")
            conn.close()

            # 3. Wrong Bearer value -> 401
            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/api/health", headers={"Authorization": "Bearer wrong"})
            r3 = conn.getresponse()
            r3.read()
            self.assertEqual(r3.status, 401)
            conn.close()

            # 4. Valid Bearer value (iOS App & Raycast scripts) -> 200
            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/api/health", headers={"Authorization": f"Bearer {guard_val}"})
            r4 = conn.getresponse()
            body4 = json.loads(r4.read().decode("utf-8"))
            self.assertEqual(r4.status, 200)
            self.assertEqual(body4["status"], "ok")
            conn.close()

            # 5. Valid Basic password (web browser session) -> 200
            b64_cred = _b64.b64encode(f"podlocal:{guard_val}".encode("utf-8")).decode("ascii")
            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/api/episodes", headers={"Authorization": f"Basic {b64_cred}"})
            r5 = conn.getresponse()
            r5.read()
            self.assertEqual(r5.status, 200)
            conn.close()
        finally:
            srv.shutdown()
            srv.server_close()

    def test_desktop_loopback_explicit_empty_api_token_overrides_env(self) -> None:
        from podcast_pipeline.web.server import create_server

        env_val = "e" * 6
        with mock.patch.dict(os.environ, {"PODLOCAL_API_TOKEN": env_val}):
            # Default api_token=None inherits PODLOCAL_API_TOKEN from environment
            srv_env = create_server(episodes_dir=self.tmpdir.name, host="127.0.0.1", port=0, demo=True, quiet=True)
            try:
                self.assertEqual(srv_env.api_token, env_val)
            finally:
                srv_env.server_close()

            # Standalone desktop wrapper passes api_token="" so embedded loopback WebView is never locked out
            srv_desktop = create_server(
                episodes_dir=self.tmpdir.name, host="127.0.0.1", port=0, demo=True, quiet=True, api_token=""
            )
            th = threading.Thread(target=srv_desktop.serve_forever, daemon=True)
            th.start()
            try:
                host, port = srv_desktop.server_address[:2]
                conn = http.client.HTTPConnection(host, port, timeout=5)
                conn.request("GET", "/api/health")
                resp = conn.getresponse()
                resp.read()
                self.assertEqual(resp.status, 200)
                conn.close()
            finally:
                srv_desktop.shutdown()
                srv_desktop.server_close()

    def test_doctor_endpoint_redacts_local_paths_and_respects_auth(self) -> None:
        from podcast_pipeline.web.server import create_server

        st, _, raw = self._request("GET", "/api/doctor")
        self.assertEqual(st, 200)
        doc = json.loads(raw)
        self.assertIn("version", doc)
        self.assertIn("audio_tools", doc)
        self.assertIn("asr_packages", doc)
        self.assertIn("episodes_library", doc)
        self.assertNotIn("episodes_dir", doc["episodes_library"])
        self.assertNotIn(str(self.episodes_dir), raw.decode("utf-8"))
        self.assertFalse(doc["auth_enabled"])

        st_html, _, raw_html = self._request("GET", "/")
        self.assertEqual(st_html, 200)
        self.assertIn('id="settings-runtime-doctor"', raw_html.decode("utf-8"))

        guard_val = "d" * 6
        srv = create_server(episodes_dir=self.episodes_dir, host="127.0.0.1", port=0, demo=True, quiet=True, api_token=guard_val)
        th = threading.Thread(target=srv.serve_forever, daemon=True)
        th.start()
        try:
            host, port = srv.server_address[:2]
            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/api/doctor", headers={"Accept": "application/json"})
            r_unauth = conn.getresponse()
            r_unauth.read()
            self.assertEqual(r_unauth.status, 401)
            conn.close()

            conn = http.client.HTTPConnection(host, port, timeout=5)
            conn.request("GET", "/api/doctor", headers={"Authorization": f"Bearer {guard_val}"})
            r_ok = conn.getresponse()
            body_ok = json.loads(r_ok.read().decode("utf-8"))
            self.assertEqual(r_ok.status, 200)
            self.assertTrue(body_ok["auth_enabled"])
            self.assertNotIn("episodes_dir", body_ok["episodes_library"])
            conn.close()
        finally:
            srv.shutdown()
            srv.server_close()


if __name__ == "__main__":
    unittest.main()
