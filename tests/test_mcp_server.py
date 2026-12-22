"""Unit and protocol conformance tests for the PodLocal MCP STDIO server."""

from __future__ import annotations

import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from podcast_pipeline.mcp_server import PodLocalMCPServer, get_mcp_tools, serve_stdio


class TestPodLocalMCPServer(unittest.TestCase):
    def _create_sample_episode(self, root: Path, episode_id: str = "ep-mlx-demo") -> Path:
        ep_dir = root / episode_id
        ep_dir.mkdir(parents=True, exist_ok=True)
        metadata = {
            "episode_id": episode_id,
            "podcast": {"title": "Apple Silicon Audio Lab"},
            "episode": {
                "title": "75x Real-Time MLX Podcast Diarization",
                "url": "https://example.com/episodes/mlx-demo",
                "published": "2026-12-18",
                "duration_human": "42:10",
                "duration_seconds": 2530,
            },
        }
        notes = {
            "episode_id": episode_id,
            "summary": "Deep dive into running 8-bit MLX Qwen3-ASR with CoreML Senko speaker diarization offline.",
            "takeaways": [
                {"title": "Zero HF_TOKEN Diarization", "detail": "CoreML Senko avoids gated Pyannote weights.", "time": "00:03:15"}
            ],
            "qa": [{"question": "How fast is MLX ASR?", "answer": "Roughly 75x real-time on M-series Macs.", "time": "00:08:00"}],
            "keywords": [{"term": "MLX", "definition": "Apple Silicon array framework for local machine learning."}],
            "highlights": [{"speaker": "SPEAKER_01", "time": "00:08:12", "quote": "A 60-minute podcast finishes in under 50 seconds locally."}],
            "mindmap": {"root": "Local Podcast AI", "branches": [{"title": "ASR", "items": ["MLX Qwen3-ASR", "faster-whisper"]}]},
            "chapters": [{"title": "Architecture Overview", "start_time": "00:00:00", "summary": "Pipeline stages."}],
            "turns": [
                {"speaker": "SPEAKER_00", "start": 0.0, "end": 12.5, "time": "00:00:00", "text": "Welcome to the Apple Silicon Audio Lab."},
                {"speaker": "SPEAKER_01", "start": 12.5, "end": 28.0, "time": "00:00:12", "text": "A 60-minute podcast finishes in under 50 seconds locally using MLX and CoreML."},
            ],
        }
        (ep_dir / "metadata.json").write_text(json.dumps(metadata, ensure_ascii=False), encoding="utf-8")
        (ep_dir / "notes.json").write_text(json.dumps(notes, ensure_ascii=False), encoding="utf-8")
        return ep_dir

    def test_initialize_notifications_ping_and_tool_schemas(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            srv = PodLocalMCPServer(episodes_dir=td)

            init_resp = srv.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "initialize",
                    "params": {"protocolVersion": "2024-11-05", "capabilities": {}, "clientInfo": {"name": "test", "version": "1.0"}},
                }
            )
            assert init_resp is not None
            self.assertEqual(init_resp["result"]["protocolVersion"], "2024-11-05")
            self.assertEqual(init_resp["result"]["serverInfo"]["name"], "podlocal")
            self.assertIn("tools", init_resp["result"]["capabilities"])

            # Notifications must produce no response
            notif_resp = srv.handle_message({"jsonrpc": "2.0", "method": "notifications/initialized"})
            self.assertIsNone(notif_resp)

            ping_resp = srv.handle_message({"jsonrpc": "2.0", "id": 2, "method": "ping"})
            assert ping_resp is not None
            self.assertEqual(ping_resp["result"], {})

            list_resp = srv.handle_message({"jsonrpc": "2.0", "id": 3, "method": "tools/list"})
            assert list_resp is not None
            tools = list_resp["result"]["tools"]
            self.assertEqual(len(tools), 6)
            for tool in tools:
                self.assertIn("name", tool)
                self.assertIn("description", tool)
                self.assertEqual(tool["inputSchema"]["type"], "object")
                self.assertIn("annotations", tool)
                self.assertIn("readOnlyHint", tool["annotations"])

    def test_library_tools_and_obsidian_split_export(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self._create_sample_episode(root)
            srv = PodLocalMCPServer(episodes_dir=root)

            # 1. list_episodes
            r_list = srv.handle_message(
                {"jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": {"name": "list_episodes", "arguments": {}}}
            )
            assert r_list is not None
            self.assertFalse(r_list["result"]["isError"])
            listed = json.loads(r_list["result"]["content"][0]["text"])
            self.assertEqual(listed["count"], 1)
            self.assertEqual(listed["episodes"][0]["episode_id"], "ep-mlx-demo")

            # 2. get_episode_notes
            r_notes = srv.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 11,
                    "method": "tools/call",
                    "params": {"name": "get_episode_notes", "arguments": {"episode_id": "ep-mlx-demo", "include_transcript": True}},
                }
            )
            assert r_notes is not None
            notes_data = json.loads(r_notes["result"]["content"][0]["text"])
            self.assertEqual(notes_data["turns_total"], 2)
            self.assertIn("75x", notes_data["qa"][0]["answer"])

            # 3. ask_podcast_library (offline BM25 mode)
            r_ask = srv.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 12,
                    "method": "tools/call",
                    "params": {
                        "name": "ask_podcast_library",
                        "arguments": {"question": "How fast does a 60-minute podcast finish?", "llm": "none"},
                    },
                }
            )
            assert r_ask is not None
            ask_data = json.loads(r_ask["result"]["content"][0]["text"])
            self.assertTrue(len(ask_data.get("citations") or []) >= 1)

            # 4. export_episode_notes with obsidian_split_transcript
            vault_dir = root / "vault"
            vault_dir.mkdir()
            r_exp = srv.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 13,
                    "method": "tools/call",
                    "params": {
                        "name": "export_episode_notes",
                        "arguments": {
                            "episode_id": "ep-mlx-demo",
                            "formats": "obsidian,srt",
                            "out_path": str(vault_dir),
                            "obsidian_split_transcript": True,
                        },
                    },
                }
            )
            assert r_exp is not None
            self.assertFalse(r_exp["result"]["isError"])
            exp_data = json.loads(r_exp["result"]["content"][0]["text"])
            obs_file = Path(exp_data["exports"]["obsidian"])
            self.assertTrue(obs_file.is_file())
            self.assertTrue((vault_dir / "Transcripts").is_dir())

    def test_search_podcasts_mocked_and_stdio_framing(self) -> None:
        fake_shows = [{"title": "Acquired", "author": "Ben & David", "feed_url": "https://example.com/acq.xml", "track_count": 200}]
        with tempfile.TemporaryDirectory() as td, patch("podcast_pipeline.feeds.search_podcasts", return_value=fake_shows):
            req_lines = (
                json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26"}})
                + "\n"
                + json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"})
                + "\n"
                + json.dumps(
                    {
                        "jsonrpc": "2.0",
                        "id": 2,
                        "method": "tools/call",
                        "params": {"name": "search_podcasts", "arguments": {"query": "Acquired"}},
                    }
                )
                + "\n"
            ).encode("utf-8")
            in_buf = io.BytesIO(req_lines)
            out_buf = io.BytesIO()
            serve_stdio(episodes_dir=td, stdin=in_buf, stdout=out_buf)

            lines = [json.loads(line) for line in out_buf.getvalue().decode("utf-8").splitlines() if line.strip()]
            self.assertEqual(len(lines), 2)
            self.assertEqual(lines[0]["result"]["protocolVersion"], "2025-03-26")
            search_payload = json.loads(lines[1]["result"]["content"][0]["text"])
            self.assertEqual(search_payload["results"][0]["title"], "Acquired")

    def test_subprocess_cli_podlocal_mcp_clean_stdout(self) -> None:
        repo_root = Path(__file__).resolve().parents[1]
        env = dict(os.environ)
        env["PYTHONPATH"] = str(repo_root / "src")
        with tempfile.TemporaryDirectory() as td:
            proc = subprocess.run(
                [sys.executable, "-m", "podcast_pipeline.cli", "mcp", "--episodes-dir", td],
                input=(
                    json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})
                    + "\n"
                    + json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
                    + "\n"
                ).encode("utf-8"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=env,
                timeout=15,
                check=True,
            )
            out_lines = [json.loads(line) for line in proc.stdout.decode("utf-8").splitlines() if line.strip()]
            self.assertEqual(len(out_lines), 2)
            self.assertEqual(out_lines[0]["result"]["serverInfo"]["name"], "podlocal")
            self.assertEqual(len(out_lines[1]["result"]["tools"]), 6)

    def test_list_episodes_demo_fallback_reports_directory_existence(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            missing_dir = Path(td) / "nonexistent-episodes-folder"
            srv_missing = PodLocalMCPServer(episodes_dir=missing_dir)
            r_demo = srv_missing.handle_message(
                {
                    "jsonrpc": "2.0",
                    "id": 20,
                    "method": "tools/call",
                    "params": {"name": "list_episodes", "arguments": {"include_demo": True}},
                }
            )
            assert r_demo is not None
            payload = json.loads(r_demo["result"]["content"][0]["text"])
            self.assertFalse(payload["episodes_dir_exists"])
            self.assertFalse(payload["points_to_single_episode"])
            self.assertEqual(payload["skipped_unreadable_count"], 0)
            self.assertTrue(payload["using_demo_fallback"])
            self.assertGreaterEqual(payload["count"], 1)
            self.assertTrue(all(ep.get("is_demo") for ep in payload["episodes"]))

            # Single-episode folder misconfiguration + unreadable sibling detection
            root = Path(td) / "library"
            ep_dir = self._create_sample_episode(root, "ep-one")
            srv_single = PodLocalMCPServer(episodes_dir=ep_dir)
            r_single = srv_single.handle_message(
                {"jsonrpc": "2.0", "id": 21, "method": "tools/call", "params": {"name": "list_episodes", "arguments": {}}}
            )
            assert r_single is not None
            p_single = json.loads(r_single["result"]["content"][0]["text"])
            self.assertTrue(p_single["episodes_dir_exists"])
            self.assertTrue(p_single["points_to_single_episode"])
            self.assertEqual(p_single["count"], 0)

            broken_dir = root / "ep-broken"
            broken_dir.mkdir(parents=True)
            (broken_dir / "notes.json").write_text("{corrupt-json", encoding="utf-8")
            srv_lib = PodLocalMCPServer(episodes_dir=root)
            r_lib = srv_lib.handle_message(
                {"jsonrpc": "2.0", "id": 22, "method": "tools/call", "params": {"name": "list_episodes", "arguments": {}}}
            )
            assert r_lib is not None
            p_lib = json.loads(r_lib["result"]["content"][0]["text"])
            self.assertFalse(p_lib["points_to_single_episode"])
            self.assertEqual(p_lib["skipped_unreadable_count"], 1)
            self.assertEqual(p_lib["count"], 1)


if __name__ == "__main__":
    unittest.main()
