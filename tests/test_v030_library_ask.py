"""Offline tests for PodLocal v0.3.0 Cross-Episode Ask Your Library (`ask_library`, `POST /api/ask`, `podlocal ask`)."""

from __future__ import annotations

import io
import json
import tempfile
import threading
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from podcast_pipeline import cli
from podcast_pipeline.synthesize import (
    LLMConfig,
    ask_library,
    retrieve_library_context,
)
from podcast_pipeline.web.demo_data import get_demo_episodes
from podcast_pipeline.web import create_server


def _demo_episode_records() -> list[dict]:
    records = []
    for ep_id, (meta, notes) in get_demo_episodes().items():
        records.append(
            {
                "episode_id": ep_id,
                "metadata": meta,
                "notes": notes,
            }
        )
    return records


class TestLibraryRetrievalAndAsk(unittest.TestCase):
    def test_retrieve_library_context_spans_multiple_episodes(self) -> None:
        episodes = _demo_episode_records()
        self.assertGreaterEqual(len(episodes), 2)

        # Query mentioning concepts present across both EN+ZH demo episodes (local / Obsidian / MLX)
        ctx = retrieve_library_context(
            episodes,
            "local Obsidian MLX Ollama podcast notes",
            top_k=6,
            max_per_episode=2,
        )
        self.assertGreater(len(ctx), 0)
        ep_ids = {c["episode_id"] for c in ctx}
        self.assertGreaterEqual(len(ep_ids), 2, f"Expected citations from >=2 episodes, got {ep_ids}")
        for item in ctx:
            self.assertIn("episode_id", item)
            self.assertIn("episode_title", item)
            self.assertIn("time", item)
            self.assertIn("start", item)
            self.assertIn("snippet", item)

    def test_ask_library_grounded_en_and_zh(self) -> None:
        episodes = _demo_episode_records()

        res_en = ask_library(episodes, "Why use Senko and local Ollama instead of cloud APIs?", llm="none")
        self.assertEqual(res_en["mode"], "grounded")
        self.assertEqual(res_en["scope"], "library")
        self.assertEqual(res_en["episodes_searched"], len(episodes))
        self.assertTrue(res_en["answer"])
        self.assertGreater(len(res_en["citations"]), 0)
        self.assertIn("episode_id", res_en["citations"][0])
        self.assertIn("episode_title", res_en["citations"][0])

        res_zh = ask_library(episodes, "本地部署 Ollama 和 Obsidian 播客笔记有什么优势？", llm="none")
        self.assertEqual(res_zh["mode"], "grounded")
        self.assertIn("播客库", res_zh["answer"])
        self.assertGreater(len(res_zh["citations"]), 0)

    def test_ask_library_mocked_llm_mode(self) -> None:
        episodes = _demo_episode_records()
        calls: list[tuple[str, str]] = []

        def fake_caller(config: LLMConfig, sys_prompt: str, user_prompt: str, **kwargs):
            calls.append((sys_prompt, user_prompt))
            return "Across your library, Senko avoids HF tokens [00:08:15] while Ollama keeps synthesis local [00:05:10]."

        res = ask_library(
            episodes,
            "How do these episodes stay offline?",
            llm="ollama:qwen3:8b",
            llm_caller=fake_caller,
        )
        self.assertEqual(res["mode"], "llm")
        self.assertEqual(res["provider"], "ollama:qwen3:8b")
        self.assertEqual(res["scope"], "library")
        self.assertIn("Senko", res["answer"])
        self.assertEqual(len(calls), 1)
        self.assertIn("Retrieved excerpts across library", calls[0][1])

    def test_ask_library_empty(self) -> None:
        res = ask_library([], "Anything?", llm="none")
        self.assertEqual(res["episodes_searched"], 0)
        self.assertEqual(res["citations"], [])
        self.assertIn("empty", res["answer"].lower())


class TestWebServerLibraryAskAPI(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.server = create_server(episodes_dir=Path(self._tmp.name), host="127.0.0.1", port=0, demo=True, quiet=True)
        self.port = self.server.server_address[1]
        self._thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self._thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self._tmp.cleanup()

    def _post_json(self, path: str, payload: dict) -> tuple[int, dict]:
        data = json.dumps(payload).encode("utf-8")
        req = Request(
            f"http://127.0.0.1:{self.port}{path}",
            data=data,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urlopen(req, timeout=10) as resp:
                return resp.status, json.loads(resp.read().decode("utf-8"))
        except HTTPError as err:
            return err.code, json.loads(err.read().decode("utf-8"))

    def test_post_api_ask_library(self) -> None:
        status, body = self._post_json(
            "/api/ask",
            {"question": "Compare MLX CoreML and Ollama Obsidian notes", "llm": "none", "top_k": 6},
        )
        self.assertEqual(status, 200)
        self.assertEqual(body["scope"], "library")
        self.assertGreaterEqual(body["episodes_searched"], 2)
        self.assertTrue(body["answer"])
        self.assertGreater(len(body["citations"]), 0)
        self.assertIn("episode_id", body["citations"][0])

    def test_post_api_ask_validation(self) -> None:
        status_empty, _ = self._post_json("/api/ask", {"question": "   "})
        self.assertEqual(status_empty, 400)

        status_long, _ = self._post_json("/api/ask", {"question": "x" * 2001})
        self.assertEqual(status_long, 400)


class TestCLIAskCommand(unittest.TestCase):
    def test_cli_ask_demo_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = cli.main(
                    [
                        "ask",
                        "Why Senko and Obsidian?",
                        "--episodes-dir",
                        tmp,
                        "--demo",
                        "--llm",
                        "none",
                        "--json",
                    ]
                )
            self.assertEqual(rc, 0)
            payload = json.loads(buf.getvalue())
            self.assertEqual(payload["scope"], "library")
            self.assertGreaterEqual(payload["episodes_searched"], 2)
            self.assertGreater(len(payload["citations"]), 0)

    def test_cli_ask_disk_library_and_single_episode(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for ep_id, (meta, notes) in get_demo_episodes().items():
                ep_dir = root / ep_id
                ep_dir.mkdir(parents=True)
                (ep_dir / "metadata.json").write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
                (ep_dir / "notes.json").write_text(json.dumps(notes, ensure_ascii=False), encoding="utf-8")

            # Library mode across disk episodes
            buf_lib = io.StringIO()
            with redirect_stdout(buf_lib):
                rc_lib = cli.main(
                    ["ask", "local Apple Silicon MLX", "--episodes-dir", str(root), "--llm", "none", "--json"]
                )
            self.assertEqual(rc_lib, 0)
            lib_data = json.loads(buf_lib.getvalue())
            self.assertEqual(lib_data["scope"], "library")
            self.assertGreaterEqual(lib_data["episodes_searched"], 2)

            # Single episode mode
            first_id = next(iter(get_demo_episodes().keys()))
            buf_ep = io.StringIO()
            with redirect_stdout(buf_ep):
                rc_ep = cli.main(
                    [
                        "ask",
                        "Senko CoreML",
                        "--episode",
                        first_id,
                        "--episodes-dir",
                        str(root),
                        "--llm",
                        "none",
                        "--json",
                    ]
                )
            self.assertEqual(rc_ep, 0)
            ep_data = json.loads(buf_ep.getvalue())
            self.assertEqual(ep_data["scope"], "episode")
            self.assertEqual(ep_data["episode_id"], first_id)

    def test_static_demo_synced_with_library_ask(self) -> None:
        demo_dir = Path(__file__).resolve().parent.parent / "docs" / "demo"
        html = (demo_dir / "index.html").read_text(encoding="utf-8")
        js = (demo_dir / "app.js").read_text(encoding="utf-8")
        self.assertIn("window.PODLOCAL_STATIC_MODE = true", html)
        self.assertIn("ask-scope-library", html)
        self.assertIn("askLibraryStatic", js)


if __name__ == "__main__":
    unittest.main()
