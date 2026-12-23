"""Offline unit tests for synthesize.py, exporters.py, and cli.py (zero network)."""

from __future__ import annotations

import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from podcast_pipeline import cli
from podcast_pipeline.exporters import (
    NOTION_MAX_BLOCKS_PER_REQUEST,
    build_notion_blocks,
    chunk_notion_blocks,
    export_notion_markdown,
    export_notion_rest_api,
    export_obsidian,
    export_srt,
    export_standalone_html,
    export_vtt,
)
from podcast_pipeline.render_notion_md import render_document_and_chunks
from podcast_pipeline.synthesize import (
    LLMConfig,
    SynthesisError,
    call_llm,
    extract_json_object,
    normalize_notes_for_ui,
    resolve_llm_config,
    synthesize_episode,
    synthesize_notes,
)


def _sample_metadata() -> dict:
    return {
        "schema_version": "1.0",
        "source_platform": "xiaoyuzhou",
        "episode_id": "ep_test_001",
        "canonical_url": "https://www.xiaoyuzhoufm.com/episode/ep_test_001?s=sharetoken",
        "podcast": {"title": "Silicon Builders", "cover_url": "https://example.com/show.jpg"},
        "episode": {
            "title": "Local AI Audio & <script>Safety</script> at $0 Cost",
            "pub_date_utc": "2026-04-01T10:00:00Z",
            "duration_seconds": 1845,
            "duration_formatted": "30:45",
            "cover_url": "https://example.com/ep.jpg",
        },
        "language": {"primary": "en", "is_bilingual": True},
        "speakers_from_shownotes": [
            {"role": "host", "name": "Alex"},
            {"role": "guest", "name": "Maya"},
        ],
        "audio": {"url": "https://example.com/ep.mp3"},
    }


def _sample_bilingual_notes() -> dict:
    return {
        "schema_version": "1.0",
        "episode_id": "ep_test_001",
        "is_bilingual": True,
        "speaker_map": {"Speaker 1": "Alex", "Speaker 2": "Maya"},
        "summary": {
            "text": "Apple Silicon unlocks 75x real-time podcast transcription locally.\n\nNo cloud API fees are needed.",
            "translation": "苹果芯片实现了本地 75 倍实时播客转录。\n\n无需任何云端 API 费用。",
        },
        "takeaways": [
            {"text": "MLX runs Qwen3-ASR at <$0.01 electricity cost.", "translation": "MLX 运行 Qwen3-ASR 电费低于 $0.01。"},
            {"text": "CoreML Senko diarizes 1h audio in seconds.", "translation": "CoreML Senko 几秒即可完成 1 小时说话人分离。"},
        ],
        "qas": [
            {
                "question": "Why run diarization before ASR?",
                "question_zh": "为什么先做说话人分离再做语音识别？",
                "answer": "Segmenting by speaker prevents cross-speaker hallucinations.",
                "answer_zh": "按说话人切片可避免跨说话人幻觉。",
            }
        ],
        "keywords": [
            {
                "term": "MLX",
                "term_zh": "苹果 MLX 框架",
                "description": "Apple Silicon array framework for unified-memory inference.",
                "description_zh": "面向苹果芯片统一内存推理的张量框架。",
            }
        ],
        "highlights": [
            {
                "time": "00:04:12",
                "start": 252,
                "speaker": "Maya",
                "text": "Your laptop is now a private AI studio.",
                "translation": "你的笔记本现在就是一座私人 AI 录音棚。",
            }
        ],
        "mindmap": [
            {
                "title": "Part 1: Local Audio Stack",
                "title_zh": "第一部分：本地音频技术栈",
                "chapters": [
                    {
                        "title": "CoreML Diarization",
                        "title_zh": "CoreML 说话人分离",
                        "bullets": [
                            {"text": "7.7s for 60 min audio", "translation": "60 分钟音频仅需 7.7 秒"},
                        ],
                    }
                ],
            }
        ],
        "chapters": [
            {
                "title": "CoreML Diarization",
                "title_zh": "CoreML 说话人分离",
                "time": "00:00:00",
                "start": 0,
                "summary": "How Senko runs on Neural Engine.",
                "summary_zh": "Senko 如何在神经网络引擎上运行。",
                "turns": [
                    {
                        "speaker": "Alex",
                        "time": "00:00:00",
                        "start": 0.0,
                        "end": 12.5,
                        "text": "Welcome Maya! How fast is local diarization today?",
                        "translation": "欢迎 Maya！如今本地说话人分离有多快？",
                    },
                    {
                        "speaker": "Maya",
                        "time": "00:00:13",
                        "start": 13.0,
                        "end": 25.0,
                        "text": "On M-series chips we regularly hit 75x real-time.",
                        "translation": "在 M 系列芯片上我们常规可以达到 75 倍实时速度。",
                    },
                ],
            }
        ],
    }


class _FakeHTTPResponse:
    def __init__(self, payload: dict) -> None:
        self._buf = io.BytesIO(json.dumps(payload).encode("utf-8"))

    def read(self) -> bytes:
        return self._buf.read()

    def __enter__(self) -> "_FakeHTTPResponse":
        return self

    def __exit__(self, *args: object) -> None:
        return None


class TestSynthesizeEngine(unittest.TestCase):
    def test_resolve_llm_config_auto_prefers_ollama(self) -> None:
        with patch.dict(os.environ, {}, clear=True):
            cfg = resolve_llm_config(
                "auto",
                ollama_probe=lambda _host: ["mistral:7b", "qwen3:8b"],
            )
            self.assertEqual(cfg.provider, "ollama")
            self.assertEqual(cfg.model, "qwen3:8b")
            self.assertTrue(cfg.base_url.endswith("/v1/chat/completions"))

    def test_resolve_llm_config_auto_fallbacks_and_error(self) -> None:
        no_ollama = lambda _host: []
        with patch.dict(os.environ, {"OPENAI_API_KEY": "mock-oa-token", "OPENAI_BASE_URL": "https://api.deepseek.com/v1"}, clear=True):
            cfg = resolve_llm_config("auto", ollama_probe=no_ollama)
            self.assertEqual(cfg.provider, "openai")
            self.assertEqual(cfg.base_url, "https://api.deepseek.com/v1/chat/completions")

        # ANTHROPIC_API_KEY is intentionally ignored after removing Claude/Anthropic support
        with patch.dict(os.environ, {"ANTHROPIC_API_KEY": "mock-removed-token"}, clear=True):
            with self.assertRaises(SynthesisError):
                resolve_llm_config("auto", ollama_probe=no_ollama)

        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(SynthesisError) as ctx:
                resolve_llm_config("auto", ollama_probe=no_ollama)
            self.assertIn("ollama serve", str(ctx.exception))
            self.assertIn("OPENAI_API_KEY", str(ctx.exception))

    def test_resolve_explicit_providers(self) -> None:
        with patch.dict(os.environ, {"OLLAMA_HOST": "http://127.0.0.1:11434"}, clear=True):
            cfg = resolve_llm_config("ollama:qwen3:14b")
            self.assertEqual(cfg.provider, "ollama")
            self.assertEqual(cfg.model, "qwen3:14b")

        with patch.dict(os.environ, {"OPENAI_BASE_URL": "http://127.0.0.1:8080/v1"}, clear=True):
            cfg = resolve_llm_config("openai:mlx-qwen")
            self.assertEqual(cfg.provider, "openai")
            self.assertEqual(cfg.model, "mlx-qwen")
            self.assertIsNone(cfg.api_key)

        with patch.dict(os.environ, {"ANTHROPIC_API_KEY": "mock-removed-token"}, clear=True):
            with self.assertRaises(SynthesisError) as ctx:
                resolve_llm_config("anthropic:claude-sonnet-5-5")
            self.assertIn("removed", str(ctx.exception).lower())

        with self.assertRaises(SynthesisError):
            resolve_llm_config("unknown:model")

    def test_extract_json_object_variants(self) -> None:
        # 1. With <think> block and ```json fence
        raw = '<think>Let me organize the JSON carefully.</think>\nHere is the result:\n```json\n{"a": 1, "b": "hello {world}"}\n```\nDone!'
        self.assertEqual(extract_json_object(raw), {"a": 1, "b": "hello {world}"})

        # 2. Unfenced prose with nested braces
        raw2 = 'Sure! {"summary": {"text": "brace } inside string"}, "ok": true} hope this helps.'
        self.assertEqual(extract_json_object(raw2)["ok"], True)

        # 3. Invalid content
        with self.assertRaises(SynthesisError):
            extract_json_object("no json anywhere")

    def test_call_llm_mocked_openai_and_removed_anthropic(self) -> None:
        captured: list = []

        def fake_urlopen(req, timeout=0):
            captured.append(req)
            return _FakeHTTPResponse({"choices": [{"message": {"content": '{"ok": "openai"}'}}]})

        sample_val = "x" * 6
        with patch("podcast_pipeline.synthesize.urlopen", side_effect=fake_urlopen):
            oa_cfg = LLMConfig(
                provider="openai",
                model="gpt-6.2-sol",
                base_url="https://api.openai.com/v1/chat/completions",
                api_key=sample_val,
            )
            res_oa = call_llm(oa_cfg, "sys", "usr")
            self.assertEqual(res_oa, '{"ok": "openai"}')
            self.assertEqual(captured[-1].get_header("Authorization"), f"Bearer {sample_val}")

            ant_cfg = LLMConfig(
                provider="anthropic",
                model="claude-sonnet-5-5",
                base_url="https://api.anthropic.com/v1/messages",
                api_key=sample_val,
            )
            with self.assertRaises(SynthesisError):
                call_llm(ant_cfg, "sys", "usr")

    def test_synthesize_single_pass_and_chunked(self) -> None:
        meta = _sample_metadata()
        transcript_raw = {
            "turns": [
                {"index": 1, "start": 0.0, "end": 10.0, "time": "00:00", "speaker": "Speaker 1", "text": "Hello everyone welcome to the show."},
                {"index": 2, "start": 10.5, "end": 24.0, "time": "00:10", "speaker": "Speaker 2", "text": "Great to be here talking about local AI audio pipelines."},
            ]
        }
        sample_out = _sample_bilingual_notes()

        # Single-pass path
        notes = synthesize_notes(
            meta,
            "Shownotes about Alex & Maya",
            transcript_raw,
            llm="ollama:qwen3:8b",
            llm_caller=lambda *_a, **_kw: "```json\n" + json.dumps(sample_out, ensure_ascii=False) + "\n```",
        )
        self.assertTrue(notes["is_bilingual"])
        self.assertEqual(len(notes["chapters"][0]["turns"]), 2)
        # Verify 100% compatibility with render_notion_md
        md, chunks, is_bi = render_document_and_chunks(meta, notes)
        self.assertTrue(is_bi)
        self.assertIn("purple_bg", md)
        self.assertGreaterEqual(len(chunks), 1)

        # Chunked path (force max_transcript_chars tiny)
        call_count = {"n": 0}

        def chunked_caller(_cfg, _sys, _usr, **_kw):
            call_count["n"] += 1
            if call_count["n"] == 1:
                overview = dict(sample_out)
                overview["chapters"] = [{k: v for k, v in sample_out["chapters"][0].items() if k != "turns"}]
                return json.dumps(overview, ensure_ascii=False)
            return json.dumps(
                {
                    "turns": [
                        {"speaker": "Alex", "time": "00:00:00", "start": 0.0, "end": 10.0, "text": "Hello everyone.", "translation": "大家好。"},
                        {"speaker": "Maya", "time": "00:00:10", "start": 10.5, "end": 24.0, "text": "Great to be here.", "translation": "很高兴来到这里。"},
                    ]
                },
                ensure_ascii=False,
            )

        with tempfile.TemporaryDirectory() as td:
            ep_dir = Path(td)
            (ep_dir / "metadata.json").write_text(json.dumps(meta), encoding="utf-8")
            (ep_dir / "shownotes.md").write_text("# Shownotes", encoding="utf-8")
            (ep_dir / "transcript_raw.json").write_text(json.dumps(transcript_raw), encoding="utf-8")

            chunked_notes = synthesize_episode(
                ep_dir,
                llm="ollama:qwen3:8b",
                max_transcript_chars=20,
                llm_caller=chunked_caller,
            )
            self.assertGreaterEqual(call_count["n"], 2)
            self.assertTrue((ep_dir / "notes.json").exists())
            self.assertEqual(len(chunked_notes["chapters"][0]["turns"]), 2)
            self.assertEqual(chunked_notes["chapters"][0]["turns"][0]["translation"], "大家好。")

    def test_normalize_notes_for_ui_legacy_shapes(self) -> None:
        legacy = {
            "summary": "Plain summary text.",
            "takeaways": ["Point 1", "Point 2"],
            "keywords": [{"key": "ASR", "desc": "Speech recognition"}],
            "highlights": [{"time": "01:30", "content": "Quoted line"}],
            "chapters": [{"title": "Intro", "time": "00:00", "summary": "Opening"}],
            "transcript": [{"speaker": "Host:", "start": 5.0, "content": "Welcome!"}],
        }
        norm = normalize_notes_for_ui(legacy, metadata={"episode_id": "legacy_1"})
        self.assertFalse(norm["is_bilingual"])
        self.assertEqual(norm["summary"]["text"], "Plain summary text.")
        self.assertEqual(norm["takeaways"][0]["text"], "Point 1")
        self.assertEqual(norm["keywords"][0]["term"], "ASR")
        self.assertEqual(norm["highlights"][0]["start"], 90.0)
        self.assertEqual(norm["chapters"][0]["turns"][0]["speaker"], "Host")


class TestExporters(unittest.TestCase):
    def test_export_obsidian_bilingual_and_file_write(self) -> None:
        meta = _sample_metadata()
        notes = _sample_bilingual_notes()
        with tempfile.TemporaryDirectory() as td:
            out_file = Path(td) / "obsidian.md"
            md = export_obsidian(meta, notes, out_path=out_file)
            self.assertTrue(out_file.exists())
            self.assertEqual(out_file.read_text(encoding="utf-8"), md)

        self.assertTrue(md.startswith("---\n"))
        self.assertIn("bilingual: true", md)
        self.assertIn("  - podcast", md)
        self.assertIn("> [!summary]", md)
        self.assertIn("> [!tip]", md)
        self.assertIn("> [!quote] 00:04:12 — Maya", md)
        self.assertIn("[[MLX]]", md)
        self.assertIn("**[00:00:00] Alex:**", md)
        self.assertIn("> *欢迎 Maya！如今本地说话人分离有多快？*", md)

    def test_export_obsidian_split_transcript_writes_companion_note(self) -> None:
        meta = _sample_metadata()
        notes = _sample_bilingual_notes()
        with tempfile.TemporaryDirectory() as td:
            out_file = Path(td) / "ep01.md"
            md = export_obsidian(
                meta,
                notes,
                out_path=out_file,
                split_transcript=True,
                transcript_subdir="Transcripts",
            )
            tr_file = Path(td) / "Transcripts" / "ep01-transcript.md"
            self.assertTrue(out_file.exists())
            self.assertTrue(tr_file.exists())
            self.assertIn('transcript: "[[Transcripts/ep01-transcript]]"', md)
            self.assertIn("[[Transcripts/ep01-transcript|Open Full Speaker-Labeled Transcript]]", md)
            self.assertNotIn("**[00:00:00] Alex:**", md)
            tr_md = tr_file.read_text(encoding="utf-8")
            self.assertIn("type: podcast-transcript", tr_md)
            self.assertIn('episode_note: "[[ep01]]"', tr_md)
            self.assertIn("**[00:00:00] Alex:**", tr_md)
            self.assertIn("> *欢迎 Maya！如今本地说话人分离有多快？*", tr_md)

    def test_export_srt_and_vtt(self) -> None:
        notes = _sample_bilingual_notes()
        srt = export_srt(notes)
        self.assertIn("1\n00:00:00,000 --> 00:00:12,500\n[Alex] Welcome Maya!", srt)
        self.assertIn("欢迎 Maya！如今本地说话人分离有多快？", srt)
        self.assertIn("2\n00:00:13,000 --> 00:00:25,000\n[Maya] On M-series chips", srt)

        vtt = export_vtt(notes)
        self.assertTrue(vtt.startswith("WEBVTT\n\n"))
        self.assertIn("00:00:00.000 --> 00:00:12.500\n[Alex] Welcome Maya!", vtt)

        # Also accepts raw transcript list without explicit `end`
        raw_turns = [{"speaker": "Host", "start": 0.0, "text": "Hello world."}]
        srt_raw = export_srt(raw_turns)
        self.assertIn("00:00:00,000 --> 00:00:02,000", srt_raw)

    def test_export_standalone_html_offline_and_xss_safe(self) -> None:
        meta = _sample_metadata()
        notes = _sample_bilingual_notes()
        html = export_standalone_html(meta, notes)
        self.assertIn("<!DOCTYPE html>", html)
        # XSS script tag in title must be escaped
        self.assertNotIn("<script>Safety</script>", html)
        self.assertIn("&lt;script&gt;Safety&lt;/script&gt;", html)
        # Zero external CDN stylesheets or scripts
        self.assertNotIn('<link rel="stylesheet" href="http', html)
        self.assertNotIn('<script src="http', html)
        # Features present
        self.assertIn("zh-block", html)
        self.assertIn("<details", html)
        self.assertIn("data-lang-mode", html)

    def test_export_notion_rest_api_block_chunking(self) -> None:
        meta = _sample_metadata()
        notes = _sample_bilingual_notes()
        # Inflate turns so total Notion blocks comfortably exceeds 220
        big_turns = [
            {
                "speaker": "Alex" if i % 2 == 0 else "Maya",
                "time": f"00:{i // 60:02d}:{i % 60:02d}",
                "start": float(i),
                "text": f"Segment {i} discussing Apple Silicon unified memory bandwidth.",
                "translation": f"第 {i} 段讨论苹果芯片统一内存带宽。",
            }
            for i in range(120)
        ]
        notes["chapters"][0]["turns"] = big_turns

        blocks = build_notion_blocks(meta, notes)
        self.assertGreater(len(blocks), 220)
        batches = chunk_notion_blocks(blocks)
        self.assertGreaterEqual(len(batches), 3)
        for batch in batches:
            self.assertLessEqual(len(batch), NOTION_MAX_BLOCKS_PER_REQUEST)

        calls: list[tuple[str, str, int]] = []

        def fake_request(method: str, endpoint: str, _token: str, payload: dict) -> dict:
            children = payload.get("children") or []
            self.assertLessEqual(len(children), NOTION_MAX_BLOCKS_PER_REQUEST)
            calls.append((method, endpoint, len(children)))
            if method == "POST":
                return {"id": "page-uuid-123", "url": "https://notion.so/page-uuid-123"}
            return {"results": []}

        dummy_cred = "mock-" + "auth"
        res = export_notion_rest_api(
            meta,
            notes,
            token=dummy_cred,
            database_id="db_test",
            request_fn=fake_request,
        )
        self.assertEqual(res["page_id"], "page-uuid-123")
        self.assertEqual(res["requests"], len(batches))
        self.assertEqual(calls[0][0], "POST")
        self.assertEqual(calls[0][1], "/pages")
        for method, endpoint, _count in calls[1:]:
            self.assertEqual(method, "PATCH")
            self.assertEqual(endpoint, "/blocks/page-uuid-123/children")

        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(ValueError):
                export_notion_rest_api(meta, notes)

    def test_export_notion_markdown_wrapper(self) -> None:
        md = export_notion_markdown(_sample_metadata(), _sample_bilingual_notes())
        self.assertIn("## Summary", md)
        self.assertIn("purple_bg", md)


class TestCLI(unittest.TestCase):
    def test_parse_export_formats(self) -> None:
        self.assertEqual(
            cli.parse_export_formats("obsidian,notion,srt,webvtt,html"),
            ["obsidian", "notion-md", "srt", "vtt", "html"],
        )
        self.assertEqual(cli.parse_export_formats("all"), ["obsidian", "notion-md", "srt", "vtt", "html"])
        with self.assertRaises(ValueError):
            cli.parse_export_formats("docx")

    def test_argparse_all_subcommands(self) -> None:
        parser = cli.build_parser()

        a_run = parser.parse_args(["run", "https://example.com/ep", "--llm", "ollama:qwen3:8b", "--export", "obsidian,srt", "--backend", "sortformer"])
        self.assertEqual(a_run.command, "run")
        self.assertEqual(a_run.llm, "ollama:qwen3:8b")
        self.assertEqual(a_run.backend, "sortformer")

        a_ing = parser.parse_args(["ingest", "sample.mp3", "--dry-run", "--json"])
        self.assertEqual(a_ing.command, "ingest")
        self.assertTrue(a_ing.dry_run)
        self.assertTrue(a_ing.as_json)

        a_tr = parser.parse_args(["transcribe", "episodes/ep1", "--backend", "senko", "--num-speakers", "2"])
        self.assertEqual(a_tr.command, "transcribe")
        self.assertEqual(a_tr.num_speakers, 2)

        a_syn = parser.parse_args(["synthesize", "episodes/ep1", "--llm", "gemini:gemini-3.8-flash", "--bilingual"])
        self.assertEqual(a_syn.command, "synthesize")
        self.assertTrue(a_syn.bilingual)

        a_exp = parser.parse_args(["export", "episodes/ep1", "--format", "all"])
        self.assertEqual(a_exp.command, "export")
        self.assertEqual(a_exp.format, "all")

        a_ui = parser.parse_args(["ui", "--host", "127.0.0.1", "--port", "9000", "--episodes-dir", "my_eps", "--demo", "--no-open"])
        self.assertEqual(a_ui.command, "ui")
        self.assertEqual(a_ui.port, 9000)
        self.assertTrue(a_ui.demo)
        self.assertTrue(a_ui.no_open)

    def test_cli_export_all_end_to_end(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            ep_dir = Path(td)
            (ep_dir / "metadata.json").write_text(json.dumps(_sample_metadata()), encoding="utf-8")
            (ep_dir / "notes.json").write_text(json.dumps(_sample_bilingual_notes()), encoding="utf-8")

            rc = cli.main(["export", str(ep_dir), "--format", "all"])
            self.assertEqual(rc, 0)
            for fname in ("obsidian.md", "final_podwise.md", "notion_payload.json", "transcript.srt", "transcript.vtt", "reader.html"):
                self.assertTrue((ep_dir / fname).exists(), f"Missing exported file {fname}")

    def test_cli_ui_delegates_to_web_server(self) -> None:
        called: dict = {}

        class _FakeServerModule:
            @staticmethod
            def serve(episodes_dir="episodes", host="127.0.0.1", port=8765, demo=False, open_browser=True):
                called.update(
                    episodes_dir=episodes_dir,
                    host=host,
                    port=port,
                    demo=demo,
                    open_browser=open_browser,
                )

        with patch.dict(sys.modules, {"podcast_pipeline.web.server": _FakeServerModule}):
            rc = cli.main(["ui", "--host", "127.0.0.1", "--port", "9876", "--episodes-dir", "/tmp/eps", "--demo", "--no-open"])
        self.assertEqual(rc, 0)
        self.assertEqual(called["host"], "127.0.0.1")
        self.assertEqual(called["port"], 9876)
        self.assertEqual(called["episodes_dir"], Path("/tmp/eps"))
        self.assertTrue(called["demo"])
        self.assertFalse(called["open_browser"])

    def test_cli_doctor_detects_missing_single_episode_and_valid_library(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            missing = root / "does-not-exist"
            rep_missing = cli.collect_doctor_report(missing)
            self.assertFalse(rep_missing["episodes_library"]["exists"])
            self.assertEqual(rep_missing["episodes_library"]["readable_episodes_count"], 0)

            ep_dir = root / "episodes" / "ep_doc_1"
            ep_dir.mkdir(parents=True)
            (ep_dir / "metadata.json").write_text(json.dumps(_sample_metadata()), encoding="utf-8")
            (ep_dir / "notes.json").write_text(json.dumps(_sample_bilingual_notes()), encoding="utf-8")

            # Pointing directly at a single episode folder instead of parent library folder
            rep_single = cli.collect_doctor_report(ep_dir)
            self.assertTrue(rep_single["episodes_library"]["exists"])
            self.assertTrue(rep_single["episodes_library"]["points_to_single_episode"])
            self.assertIn("parent library directory", str(rep_single["episodes_library"]["hint"]))
            self.assertNotIn(str(root), str(rep_single["episodes_library"]["hint"]))

            # Pointing at the parent library folder
            buf = io.StringIO()
            with patch("sys.stdout", buf):
                rc = cli.main(["doctor", "--episodes-dir", str(root / "episodes"), "--json"])
            self.assertEqual(rc, 0)
            parsed = json.loads(buf.getvalue())
            self.assertTrue(parsed["episodes_library"]["exists"])
            self.assertEqual(parsed["episodes_library"]["readable_episodes_count"], 1)

            # Non-object root JSON in notes.json raises clean ValueError and counts as skipped_unreadable
            non_obj_dir = root / "bad_lib" / "ep_array"
            non_obj_dir.mkdir(parents=True)
            (non_obj_dir / "notes.json").write_text("[]", encoding="utf-8")
            with self.assertRaises(ValueError):
                cli._load_episode_data(non_obj_dir)
            rep_bad = cli.collect_doctor_report(root / "bad_lib")
            self.assertEqual(rep_bad["episodes_library"]["readable_episodes_count"], 0)
            self.assertEqual(rep_bad["episodes_library"]["skipped_unreadable_count"], 1)
            self.assertIn("failed to load", str(rep_bad["episodes_library"]["hint"]))

    def test_dockerfile_copies_readme_required_by_hatchling(self) -> None:
        repo_root = Path(__file__).resolve().parents[1]
        dockerfile_text = (repo_root / "Dockerfile").read_text(encoding="utf-8")
        self.assertIn("README.md", dockerfile_text)


    def test_docker_compose_excludes_removed_anthropic_env(self) -> None:
        repo_root = Path(__file__).resolve().parents[1]
        compose_text = (repo_root / "docker-compose.yml").read_text(encoding="utf-8")
        self.assertNotIn("ANTHROPIC_API_KEY", compose_text)
        self.assertIn("PODLOCAL_API_TOKEN", compose_text)


if __name__ == "__main__":
    unittest.main()
