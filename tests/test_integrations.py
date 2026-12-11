"""Tests for Raycast Script Commands and quick-capture integrations."""

from __future__ import annotations

import json
import os
import subprocess
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
CAPTURE_SCRIPT = REPO_ROOT / "integrations" / "raycast" / "podlocal-capture.sh"
ASK_SCRIPT = REPO_ROOT / "integrations" / "raycast" / "podlocal-ask.sh"


class _MockPodLocalHandler(BaseHTTPRequestHandler):
    recorded_requests: list[dict] = []

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8") if length else "{}"
        payload = json.loads(raw)
        self.__class__.recorded_requests.append(
            {
                "path": self.path,
                "auth": self.headers.get("Authorization"),
                "payload": payload,
            }
        )
        if self.path == "/api/jobs":
            body = json.dumps({"job_id": "job-test-42", "status": "queued"}).encode("utf-8")
            self.send_response(202)
        elif self.path == "/api/ask":
            body = json.dumps(
                {
                    "answer": "MLX runs at ~75x real-time on Apple Silicon.",
                    "citations": [
                        {
                            "episode_title": "Local AI Deep Dive",
                            "timestamp": "00:12:34",
                            "quote": "56 minutes finished in 45 seconds.",
                        }
                    ],
                }
            ).encode("utf-8")
            self.send_response(200)
        else:
            body = json.dumps({"error": "Not found"}).encode("utf-8")
            self.send_response(404)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt: str, *args: object) -> None:
        return


class RaycastIntegrationsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), _MockPodLocalHandler)
        cls.port = cls.server.server_address[1]
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self) -> None:
        _MockPodLocalHandler.recorded_requests.clear()

    def test_scripts_exist_valid_syntax_and_raycast_headers(self) -> None:
        for script in (CAPTURE_SCRIPT, ASK_SCRIPT):
            self.assertTrue(script.is_file(), f"Missing {script}")
            text = script.read_text(encoding="utf-8")
            self.assertIn("@raycast.schemaVersion 1", text)
            self.assertIn("@raycast.title", text)
            self.assertIn("@raycast.mode", text)
            res = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)

    def test_capture_script_queues_job_with_bearer_token(self) -> None:
        env = {
            **os.environ,
            "PODLOCAL_URL": f"http://127.0.0.1:{self.port}",
            "PODLOCAL_API_TOKEN": "secret-token-123",
        }
        res = subprocess.run(
            ["bash", str(CAPTURE_SCRIPT), "https://www.xiaoyuzhoufm.com/episode/abc123"],
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        self.assertIn("Queued in PodLocal (job-test-42)", res.stdout)
        self.assertEqual(len(_MockPodLocalHandler.recorded_requests), 1)
        req = _MockPodLocalHandler.recorded_requests[0]
        self.assertEqual(req["path"], "/api/jobs")
        self.assertEqual(req["auth"], "Bearer secret-token-123")
        self.assertEqual(req["payload"]["url"], "https://www.xiaoyuzhoufm.com/episode/abc123")

    def test_capture_script_rejects_non_http_url(self) -> None:
        env = {**os.environ, "PODLOCAL_URL": f"http://127.0.0.1:{self.port}"}
        res = subprocess.run(
            ["bash", str(CAPTURE_SCRIPT), "javascript:alert(1)"],
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("Unsupported URL", res.stdout)
        self.assertEqual(len(_MockPodLocalHandler.recorded_requests), 0)

    def test_ask_script_formats_answer_and_citations(self) -> None:
        env = {**os.environ, "PODLOCAL_URL": f"http://127.0.0.1:{self.port}"}
        res = subprocess.run(
            ["bash", str(ASK_SCRIPT), "How fast is MLX transcription?"],
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
        self.assertIn("75x real-time", res.stdout)
        self.assertIn("[00:12:34] Local AI Deep Dive", res.stdout)
        self.assertEqual(_MockPodLocalHandler.recorded_requests[0]["path"], "/api/ask")


if __name__ == "__main__":
    unittest.main()
