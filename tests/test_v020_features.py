"""Offline unit tests for PodLocal v0.2.0 features (zero network, zero GPU/MLX required).

Covers:
- PEP 508 pyproject.toml markers & cross-platform faster-whisper ASR dispatch
- OPML import, RSS/Atom parsing, feed diffing/dedup, watch --once, and CLI feed/watch commands
- Episode Q&A (`retrieve_episode_context` & `ask_episode` in grounded + mocked LLM modes)
- Dockerfile & docker-compose.yml structure and security hygiene
"""

from __future__ import annotations

import json
import math
import os
from pathlib import Path
import struct
import sys
import tempfile
import tomllib
import types
import unittest
from unittest.mock import patch
import wave

from podcast_pipeline import cli
from podcast_pipeline.feeds import (
    FeedError,
    add_feed,
    check_feeds,
    import_opml,
    list_feeds,
    parse_feed_entries,
    parse_opml,
    remove_feed,
    watch_feeds,
)
from podcast_pipeline.synthesize import ask_episode, retrieve_episode_context
from podcast_pipeline.transcribe import (
    resolve_asr_backend,
    run_transcription_pipeline,
)

REPO_ROOT = Path(__file__).resolve().parents[1]

SAMPLE_OPML = """<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0">
  <head><title>My Podcasts</title></head>
  <body>
    <outline text="Tech">
      <outline type="rss" text="Silicon Builders" title="Silicon Builders" xmlUrl="https://example.com/silicon.xml" htmlUrl="https://example.com" />
      <outline type="rss" text="Duplicate Feed" xmlurl="https://example.com/silicon.xml" />
      <outline type="rss" text="Local File Blocked" xmlUrl="file:///etc/passwd" />
    </outline>
    <outline type="rss" text="AI Weekly" xmlUrl="https://feeds.example.org/ai-weekly.rss" />
  </body>
</opml>
"""

SAMPLE_RSS = """<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <title>Silicon Builders</title>
    <item>
      <title>Ep 42: CoreML Diarization Deep Dive</title>
      <guid>ep-42-guid</guid>
      <link>https://example.com/episodes/42</link>
      <pubDate>Tue, 07 Apr 2026 08:00:00 GMT</pubDate>
      <enclosure url="https://cdn.example.com/ep42.mp3" type="audio/mpeg" length="123456" />
    </item>
    <item>
      <title>Ep 41: MLX Quantization Tricks</title>
      <guid>ep-41-guid</guid>
      <link>https://example.com/episodes/41</link>
      <enclosure url="https://cdn.example.com/ep41.mp3" type="audio/mpeg" length="123456" />
    </item>
  </channel>
</rss>
"""

SAMPLE_ATOM = """<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>AI Weekly Atom</title>
  <entry>
    <id>urn:uuid:atom-ep-1</id>
    <title>Atom Episode 1</title>
    <published>2026-04-06T12:00:00Z</published>
    <link rel="alternate" href="https://feeds.example.org/ep1" />
    <link rel="enclosure" type="audio/mpeg" href="https://feeds.example.org/ep1.mp3" />
  </entry>
</feed>
"""


def _write_synthetic_wav(path: Path, duration_sec: float = 1.0, sr: int = 16000) -> Path:
    n = int(duration_sec * sr)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        frames = bytearray()
        for i in range(n):
            sample = int(8000 * math.sin(2.0 * math.pi * 440.0 * i / sr))
            frames.extend(struct.pack("<h", sample))
        wf.writeframes(bytes(frames))
    return path


def _sample_notes_for_rag() -> dict:
    return {
        "schema_version": "1.0",
        "episode_id": "ep_rag_01",
        "is_bilingual": True,
        "summary": {
            "text": "Deep dive on CoreML Senko diarization and MLX Qwen3-ASR hitting 75x real-time.",
            "translation": "深度剖析 CoreML Senko 说话人分离与 MLX Qwen3-ASR 达到 75 倍实时速度。",
        },
        "takeaways": [
            {
                "text": "Senko runs on Apple Neural Engine with zero HuggingFace token required.",
                "translation": "Senko 在苹果神经网络引擎上运行，无需 HuggingFace 令牌。",
            }
        ],
        "qas": [
            {
                "question": "Why choose Senko instead of Pyannote?",
                "question_zh": "为什么选择 Senko 而不是 Pyannote？",
                "answer": "Senko uses CoreML CAM++ embeddings with zero gated HuggingFace tokens and finishes 1 hour in 7.7 seconds.",
                "answer_zh": "Senko 使用 CoreML CAM++，无需申请 HuggingFace 权限，1 小时音频仅需 7.7 秒。",
            }
        ],
        "highlights": [
            {
                "time": "00:14:22",
                "start": 862.0,
                "speaker": "Maya",
                "text": "CoreML Senko finishes a 60-minute podcast in 7.7 seconds with zero tokens.",
                "translation": "CoreML Senko 只需 7.7 秒就能完成 60 分钟播客分离，且无需任何令牌。",
            }
        ],
        "chapters": [
            {
                "title": "Diarization Benchmarks",
                "time": "00:10:00",
                "start": 600.0,
                "summary": "Comparing Senko and Pyannote.",
                "turns": [
                    {
                        "speaker": "Alex",
                        "time": "00:14:05",
                        "start": 845.0,
                        "end": 860.0,
                        "text": "Why did you replace Pyannote with Senko in the pipeline?",
                        "translation": "你为什么在流水线里用 Senko 替换了 Pyannote？",
                    },
                    {
                        "speaker": "Maya",
                        "time": "00:14:22",
                        "start": 862.0,
                        "end": 885.0,
                        "text": "Pyannote requires gated HuggingFace tokens, whereas Senko runs natively on CoreML in 7.7 seconds.",
                        "translation": "Pyannote 需要申请 HuggingFace 令牌，而 Senko 原生运行在 CoreML 上只需 7.7 秒。",
                    },
                ],
            }
        ],
    }


class TestCrossPlatformASRAndPackaging(unittest.TestCase):
    def test_pyproject_v020_pep508_markers_and_whisper_extra(self) -> None:
        data = tomllib.loads((REPO_ROOT / "pyproject.toml").read_text(encoding="utf-8"))
        self.assertGreaterEqual(tuple(int(x) for x in data["project"]["version"].split(".")), (0, 2, 0))
        deps = data["project"]["dependencies"]
        mlx_dep = next((d for d in deps if d.startswith("mlx-audio")), "")
        senko_dep = next((d for d in deps if d.startswith("senko")), "")
        self.assertIn("sys_platform == 'darwin'", mlx_dep)
        self.assertIn("platform_machine == 'arm64'", mlx_dep)
        self.assertIn("sys_platform == 'darwin'", senko_dep)
        self.assertIn("faster-whisper>=1.1.0", data["project"]["optional-dependencies"]["whisper"])

    def test_resolve_asr_backend_fallback_to_faster_whisper(self) -> None:
        self.assertEqual(resolve_asr_backend("mlx"), "mlx")
        self.assertEqual(resolve_asr_backend("faster-whisper"), "faster-whisper")

        def fake_find_spec(name: str):
            return object() if name == "faster_whisper" else None

        with patch("podcast_pipeline.transcribe.importlib.util.find_spec", side_effect=fake_find_spec):
            self.assertEqual(resolve_asr_backend("auto"), "faster-whisper")

        with patch("podcast_pipeline.transcribe.importlib.util.find_spec", return_value=None):
            with self.assertRaises(RuntimeError) as ctx:
                resolve_asr_backend("auto")
            self.assertIn("podlocal[whisper]", str(ctx.exception))

    def test_faster_whisper_pipeline_mocked_without_mlx_or_senko(self) -> None:
        class _FakeSegment:
            def __init__(self, start: float, end: float, text: str) -> None:
                self.start = start
                self.end = end
                self.text = text

        class _FakeInfo:
            language = "en"

        class _FakeWhisperModel:
            init_calls: list[tuple[str, str, str]] = []

            def __init__(self, model_name: str, device: str = "cpu", compute_type: str = "int8") -> None:
                _FakeWhisperModel.init_calls.append((model_name, device, compute_type))

            def transcribe(self, _path: str, language=None, vad_filter=True):
                segs = [
                    _FakeSegment(0.0, 0.4, "Hello from Docker Linux."),
                    _FakeSegment(0.5, 0.9, "Faster Whisper works offline."),
                ]
                return iter(segs), _FakeInfo()

        fake_fw_mod = types.ModuleType("faster_whisper")
        fake_fw_mod.WhisperModel = _FakeWhisperModel  # type: ignore[attr-defined]

        with tempfile.TemporaryDirectory() as td:
            ep_dir = Path(td)
            wav_file = _write_synthetic_wav(ep_dir / "audio.wav", duration_sec=1.0)
            (ep_dir / "metadata.json").write_text(
                json.dumps({"episode_id": "docker_ep_1", "episode": {"title": "Docker Test"}}),
                encoding="utf-8",
            )

            with (
                patch.dict(sys.modules, {"faster_whisper": fake_fw_mod}),
                patch("podcast_pipeline.transcribe.normalize_to_wav", return_value=wav_file),
                patch("podcast_pipeline.transcribe.diarize_audio", side_effect=ImportError("no coreml on linux")),
            ):
                payload = run_transcription_pipeline(
                    ep_dir,
                    asr_backend="faster-whisper",
                    verbose=False,
                )

            self.assertEqual(payload["models"]["asr_backend"], "faster-whisper")
            self.assertEqual(payload["models"]["asr"], "faster-whisper/small")
            self.assertEqual(payload["models"]["diarization"], "none")
            self.assertGreaterEqual(payload["turn_count"], 1)
            self.assertIn("Hello from Docker Linux.", payload["turns"][0]["text"])
            self.assertTrue((ep_dir / "transcript_raw.json").exists())
            self.assertTrue((ep_dir / "transcript_raw.md").exists())


class TestFeedsAndOPML(unittest.TestCase):
    def test_parse_opml_and_import_dedup(self) -> None:
        parsed = parse_opml(SAMPLE_OPML)
        self.assertEqual(len(parsed), 2)
        self.assertEqual(parsed[0]["url"], "https://example.com/silicon.xml")
        self.assertEqual(parsed[1]["url"], "https://feeds.example.org/ai-weekly.rss")

        with tempfile.TemporaryDirectory() as td:
            feeds_file = Path(td) / "feeds.json"
            opml_file = Path(td) / "subs.opml"
            opml_file.write_text(SAMPLE_OPML, encoding="utf-8")

            res1 = import_opml(opml_file, feeds_file=feeds_file)
            self.assertEqual(res1["added_count"], 2)
            self.assertEqual(res1["skipped"], 0)
            self.assertEqual(len(list_feeds(feeds_file)), 2)

            # Re-importing same XML text skips all duplicates
            res2 = import_opml(SAMPLE_OPML, feeds_file=feeds_file, is_xml_text=True)
            self.assertEqual(res2["added_count"], 0)
            self.assertEqual(res2["skipped"], 2)

            # Add + remove lifecycle
            added = add_feed("https://example.com/extra.xml", feeds_file=feeds_file, title="Extra Show")
            self.assertEqual(added["title"], "Extra Show")
            self.assertTrue(remove_feed(added["id"], feeds_file=feeds_file))
            self.assertFalse(remove_feed("nonexistent", feeds_file=feeds_file))

            with self.assertRaises(FeedError):
                add_feed("file:///etc/passwd", feeds_file=feeds_file)

    def test_parse_rss_and_atom_and_watch_dedup(self) -> None:
        rss_title, rss_items = parse_feed_entries(SAMPLE_RSS, "https://example.com/silicon.xml")
        self.assertEqual(rss_title, "Silicon Builders")
        self.assertEqual(len(rss_items), 2)
        self.assertEqual(rss_items[0]["guid"], "ep-42-guid")
        self.assertEqual(rss_items[0]["audio_url"], "https://cdn.example.com/ep42.mp3")

        atom_title, atom_items = parse_feed_entries(SAMPLE_ATOM, "https://feeds.example.org/atom.xml")
        self.assertEqual(atom_title, "AI Weekly Atom")
        self.assertEqual(len(atom_items), 1)
        self.assertEqual(atom_items[0]["audio_url"], "https://feeds.example.org/ep1.mp3")

        with tempfile.TemporaryDirectory() as td:
            ep_dir = Path(td) / "episodes"
            feeds_file = ep_dir / "feeds.json"
            add_feed("https://example.com/silicon.xml", feeds_file=feeds_file)
            add_feed("https://feeds.example.org/atom.xml", feeds_file=feeds_file)

            # Pre-seed ep42 as already existing in episodes_dir to verify directory dedup
            existing_ep = ep_dir / "existing_42"
            existing_ep.mkdir(parents=True, exist_ok=True)
            (existing_ep / "metadata.json").write_text(
                json.dumps({"episode_id": "existing_42", "audio": {"url": "https://cdn.example.com/ep42.mp3"}}),
                encoding="utf-8",
            )

            xml_map = {
                "https://example.com/silicon.xml": SAMPLE_RSS,
                "https://feeds.example.org/atom.xml": SAMPLE_ATOM,
            }

            discovered = check_feeds(ep_dir, feeds_file=feeds_file, limit_per_feed=2, fetch_fn=lambda u: xml_map[u])
            guids = {d["guid"] for d in discovered}
            # ep-42 skipped because audio_url already exists in episodes_dir
            self.assertEqual(guids, {"ep-41-guid", "urn:uuid:atom-ep-1"})

            # watch_feeds once=True processes them and records seen_guids
            processed_guids: list[str] = []

            def fake_processor(item: dict) -> dict:
                processed_guids.append(item["guid"])
                return {"episode_id": item["guid"], "title": item["title"]}

            summary1 = watch_feeds(
                ep_dir,
                feeds_file=feeds_file,
                once=True,
                limit_per_feed=2,
                fetch_fn=lambda u: xml_map[u],
                processor_fn=fake_processor,
                verbose=False,
            )
            self.assertEqual(summary1["discovered"], 2)
            self.assertEqual(set(processed_guids), {"ep-41-guid", "urn:uuid:atom-ep-1"})

            # Second watch cycle finds zero new items
            summary2 = watch_feeds(
                ep_dir,
                feeds_file=feeds_file,
                once=True,
                limit_per_feed=2,
                fetch_fn=lambda u: xml_map[u],
                processor_fn=fake_processor,
                verbose=False,
            )
            self.assertEqual(summary2["discovered"], 0)

    def test_cli_feed_and_watch_parsers(self) -> None:
        parser = cli.build_parser()
        a_add = parser.parse_args(["feed", "add", "https://example.com/rss.xml", "--title", "My Show"])
        self.assertEqual(a_add.command, "feed")
        self.assertEqual(a_add.feed_command, "add")

        a_imp = parser.parse_args(["feed", "import", "podcasts.opml"])
        self.assertEqual(a_imp.feed_command, "import")

        a_watch = parser.parse_args(["watch", "--once", "--interval", "1800", "--limit", "2", "--asr-backend", "faster-whisper"])
        self.assertEqual(a_watch.command, "watch")
        self.assertTrue(a_watch.once)
        self.assertEqual(a_watch.limit, 2)
        self.assertEqual(a_watch.asr_backend, "faster-whisper")


class TestAskEpisodeRAG(unittest.TestCase):
    def test_retrieve_and_ask_grounded_en_and_zh(self) -> None:
        meta = {"episode_id": "ep_rag_01", "episode": {"title": "CoreML Audio"}}
        notes = _sample_notes_for_rag()

        ctx_en = retrieve_episode_context(notes, "Why Senko instead of Pyannote?", top_k=4)
        self.assertGreaterEqual(len(ctx_en), 2)
        self.assertTrue(any("Senko" in c["snippet"] for c in ctx_en))

        ctx_zh = retrieve_episode_context(notes, "为什么选择 Senko 而不是 Pyannote", top_k=4)
        self.assertGreaterEqual(len(ctx_zh), 1)

        # Grounded fallback with no LLM configured
        with patch.dict(os.environ, {}, clear=True):
            ans = ask_episode(meta, notes, "Why Senko instead of Pyannote?", llm="auto", ollama_probe=lambda _: [])
        self.assertEqual(ans["mode"], "grounded")
        self.assertIsNone(ans["provider"])
        self.assertIn("Senko", ans["answer"])
        self.assertGreaterEqual(len(ans["citations"]), 1)
        citation_times = {c["time"] for c in ans["citations"]}
        self.assertIn("00:14:22", citation_times)
        self.assertIn(862.0, {c["start"] for c in ans["citations"]})

        # Mocked LLM mode
        llm_ans = ask_episode(
            meta,
            notes,
            "Why Senko?",
            llm="ollama:qwen3:8b",
            llm_caller=lambda *_a, **_kw: "Senko avoids gated HuggingFace tokens and runs in 7.7s [00:14:22].",
        )
        self.assertEqual(llm_ans["mode"], "llm")
        self.assertEqual(llm_ans["provider"], "ollama:qwen3:8b")
        self.assertIn("[00:14:22]", llm_ans["answer"])

        with self.assertRaises(ValueError):
            ask_episode(meta, notes, "   ")


class TestDockerArtifacts(unittest.TestCase):
    def test_dockerfile_and_compose_structure(self) -> None:
        dockerfile = (REPO_ROOT / "Dockerfile").read_text(encoding="utf-8")
        self.assertIn("FROM python:3.12-slim", dockerfile)
        self.assertIn("ffmpeg", dockerfile)
        self.assertIn('".[whisper]"', dockerfile)
        self.assertIn("USER podlocal", dockerfile)
        self.assertIn("EXPOSE 8765", dockerfile)
        self.assertIn("HEALTHCHECK", dockerfile)
        self.assertIn('"podlocal", "ui", "--host", "0.0.0.0"', dockerfile)

        compose = (REPO_ROOT / "docker-compose.yml").read_text(encoding="utf-8")
        self.assertIn("podlocal:", compose)
        self.assertIn("8765:8765", compose)
        self.assertIn("./episodes:/data/episodes", compose)
        self.assertIn("OLLAMA_HOST", compose)
        self.assertIn("ollama:", compose)
        self.assertIn("profiles:", compose)


if __name__ == "__main__":
    unittest.main()
