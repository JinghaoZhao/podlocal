"""Offline unit & integration tests for PodLocal Web Server (`podcast_pipeline.web`)."""

from __future__ import annotations

import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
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
        conn = http.client.HTTPConnection(self.host, self.port, timeout=5)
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

        for asset, expected_ct in (
            ("/static/styles.css", "text/css"),
            ("/static/app.js", "application/javascript"),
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


if __name__ == "__main__":
    unittest.main()
