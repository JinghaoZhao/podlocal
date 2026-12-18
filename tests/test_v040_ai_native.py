"""Offline unit tests for PodLocal v0.4.0 AI-Native Global Podcast Client features.

Covers (100% offline, zero external HTTP calls):
- `config_store.py`: PROVIDER_PRESETS, SUPPORTED_TARGET_LANGUAGES, `0o600` persistence,
  API key masking, per-provider key retention, `resolve_saved_llm_config`, and
  mocked `test_llm_connection` (Ollama, Gemini/OpenAI-compat, Anthropic, error handling)
- Multi-language bilingual mode (`--target-lang`): prompt generation, `notes.json`
  `target_language`, saved config default, Obsidian/HTML/SRT dynamic language labels,
  and 100% backward compatibility with `render_notion_md`
- Built-in Podcast Discovery & Episode Browser (`search_podcasts`, `preview_feed_episodes`,
  SSRF `validate_public_feed_url`, and `podlocal search` CLI)
"""

from __future__ import annotations

import io
import json
import os
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

from podcast_pipeline import cli
from podcast_pipeline.config_store import (
    CONFIG_PATH_ENV,
    PROVIDER_PRESETS,
    PROVIDER_PRESETS_BY_ID,
    SUPPORTED_TARGET_LANGUAGES,
    get_public_config,
    load_config,
    mask_api_key,
    normalize_target_language,
    resolve_saved_llm_config,
    save_config,
    test_llm_connection,
)
from podcast_pipeline.exporters import export_obsidian, export_srt, export_standalone_html
from podcast_pipeline.feeds import (
    FeedError,
    preview_feed_episodes,
    search_podcasts,
    validate_public_feed_url,
)
from podcast_pipeline.render_notion_md import render_document_and_chunks
from podcast_pipeline.synthesize import resolve_llm_config, synthesize_notes


class _FakeHTTPResponse:
    def __init__(self, payload: dict) -> None:
        self._buf = io.BytesIO(json.dumps(payload).encode("utf-8"))

    def read(self) -> bytes:
        return self._buf.read()

    def __enter__(self) -> "_FakeHTTPResponse":
        return self

    def __exit__(self, *args: object) -> None:
        return None


SAMPLE_ITUNES_RESPONSE = {
    "resultCount": 3,
    "results": [
        {
            "collectionId": 1434243584,
            "collectionName": "Lex Fridman Podcast",
            "artistName": "Lex Fridman",
            "feedUrl": "https://lexfridman.com/feed/podcast/",
            "artworkUrl600": "https://cdn.example.com/lex600.jpg",
            "trackCount": 460,
            "genres": ["Technology", "Podcasts", "Science"],
            "country": "USA",
            "collectionViewUrl": "https://podcasts.apple.com/us/podcast/id1434243584",
        },
        {
            "collectionId": 999999,
            "collectionName": "No Feed Show",
            "artistName": "Private Host",
            "feedUrl": "",
            "trackCount": 12,
        },
        {
            "collectionId": 1434243585,
            "collectionName": "Lex Fridman Duplicate",
            "artistName": "Lex Fridman",
            "feedUrl": "https://lexfridman.com/feed/podcast/",
            "trackCount": 460,
        },
    ],
}

SAMPLE_DISCOVERY_RSS = """<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel>
    <title>Acquired</title>
    <description><![CDATA[<p>Every company has a story. Learn the playbooks behind the world's greatest companies.</p>]]></description>
    <itunes:image href="https://cdn.example.com/acquired.jpg" />
    <item>
      <title>NVIDIA Part III: The Dawn of the AI Era</title>
      <guid>acq-nvidia-3</guid>
      <link>https://www.acquired.fm/episodes/nvidia-3</link>
      <pubDate>Sun, 15 Mar 2026 10:00:00 GMT</pubDate>
      <itunes:duration>14465</itunes:duration>
      <description><![CDATA[<p>Ben &amp; David unpack <b>CUDA</b> and Hopper.</p>]]></description>
      <enclosure url="https://cdn.example.com/acq-nvidia-3.mp3" type="audio/mpeg" length="999999" />
    </item>
    <item>
      <title>TSMC</title>
      <guid>acq-tsmc</guid>
      <link>https://www.acquired.fm/episodes/tsmc</link>
      <pubDate>Sun, 01 Mar 2026 10:00:00 GMT</pubDate>
      <itunes:duration>03:20:10</itunes:duration>
      <description>Morris Chang's foundry revolution.</description>
      <enclosure url="https://cdn.example.com/acq-tsmc.mp3" type="audio/mpeg" length="888888" />
    </item>
  </channel>
</rss>
"""


class TestConfigStore(unittest.TestCase):
    def test_presets_and_target_languages_complete(self) -> None:
        ids = {p["id"] for p in PROVIDER_PRESETS}
        expected = {
            "ollama",
            "gemini",
            "deepseek",
            "openrouter",
            "siliconflow",
            "openai",
            "anthropic",
            "groq",
            "together",
            "mistral",
            "xai",
            "lmstudio",
            "vllm",
            "custom",
        }
        self.assertEqual(len(PROVIDER_PRESETS), 14)
        self.assertEqual(ids, expected)
        self.assertEqual(
            PROVIDER_PRESETS_BY_ID["gemini"]["default_base_url"],
            "https://generativelanguage.googleapis.com/v1beta/openai",
        )
        self.assertEqual(PROVIDER_PRESETS_BY_ID["gemini"]["badge"], "Free Tier")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["gemini"]["default_model"], "gemini-3.8-flash")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["groq"]["default_base_url"], "https://api.groq.com/openai/v1")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["groq"]["default_model"], "openai/gpt-oss-120b")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["groq"]["badge"], "Ultra-Fast Free Tier")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["openrouter"]["default_model"], "google/gemini-3.8-flash")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["siliconflow"]["default_model"], "deepseek-ai/DeepSeek-V4.1-Flash")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["deepseek"]["default_model"], "deepseek-flash")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["openai"]["default_model"], "gpt-6.2-sol")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["anthropic"]["default_model"], "claude-sonnet-5-5")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["xai"]["default_model"], "grok-4.7")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["mistral"]["default_model"], "mistral-large-latest")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["ollama"]["default_model"], "qwen3:8b")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["together"]["default_model"], "Qwen/Qwen3-32B")
        self.assertEqual(PROVIDER_PRESETS_BY_ID["vllm"]["default_base_url"], "http://localhost:8000/v1")
        self.assertFalse(PROVIDER_PRESETS_BY_ID["vllm"]["requires_api_key"])

        # Hard December 2026 policy: ZERO deprecated 2025 model slugs in defaults or curated suggestions
        deprecated_blocklist = {
            "gemini-2.5-flash",
            "gemini-2.5-pro",
            "gemini-2.0-flash",
            "google/gemini-2.5-flash",
            "gpt-4o-mini",
            "openai/gpt-4o-mini",
            "gpt-4o",
            "gpt-5",
            "gpt-4.1",
            "gpt-4.1-mini",
            "gpt-4o-mini-transcribe",
            "whisper-1",
            "claude-3-5-haiku-latest",
            "claude-3-5-sonnet-latest",
            "claude-sonnet-4-20250514",
            "grok-3-mini",
            "grok-3",
        }
        for preset in PROVIDER_PRESETS:
            self.assertNotIn(preset["default_model"], deprecated_blocklist, f"Deprecated default in {preset['id']}")
            for m in preset.get("suggested_models") or []:
                self.assertNotIn(m, deprecated_blocklist, f"Deprecated suggested model {m} in {preset['id']}")

        lang_codes = [item["code"] for item in SUPPORTED_TARGET_LANGUAGES]
        self.assertEqual(lang_codes, ["none", "zh", "en", "ja", "ko", "es", "fr", "de", "pt"])
        self.assertEqual(normalize_target_language("jp"), "ja")
        self.assertEqual(normalize_target_language("kr"), "ko")
        self.assertEqual(normalize_target_language("zh-CN"), "zh")
        self.assertEqual(normalize_target_language("monolingual"), "none")
        with self.assertRaises(ValueError):
            normalize_target_language("klingon")

    def test_save_load_mask_permissions_and_switching(self) -> None:
        fixture_gemini = "synthetic-fixture-val-1234567890ABCD"
        fixture_deepseek = "synthetic-fixture-val-9876543210WXYZ"

        with tempfile.TemporaryDirectory() as td:
            cfg_path = Path(td) / "nested" / "config.json"

            # Save Gemini config
            pub = save_config(
                {
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "api_key": fixture_gemini,
                    "target_language": "ja",
                },
                config_path=cfg_path,
            )
            self.assertTrue(cfg_path.exists())
            mode = stat.S_IMODE(cfg_path.stat().st_mode)
            self.assertEqual(mode, 0o600)

            # Public config MUST NOT contain raw credential anywhere
            pub_json = json.dumps(pub)
            self.assertNotIn(fixture_gemini, pub_json)
            self.assertTrue(pub["llm"]["has_api_key"])
            self.assertEqual(pub["llm"]["api_key_masked"], mask_api_key(fixture_gemini))
            self.assertTrue(pub["llm"]["api_key_masked"].endswith("ABCD"))
            self.assertEqual(pub["target_language"], "ja")

            # Updating target_language without passing api_key preserves saved credential
            pub2 = save_config({"target_language": "ko"}, config_path=cfg_path)
            self.assertEqual(pub2["target_language"], "ko")
            self.assertEqual(load_config(cfg_path)["llm"]["api_key"], fixture_gemini)

            # Switch to DeepSeek, then switch back to Gemini -> Gemini key remembered!
            save_config({"provider": "deepseek", "api_key": fixture_deepseek}, config_path=cfg_path)
            self.assertEqual(load_config(cfg_path)["llm"]["api_key"], fixture_deepseek)

            save_config({"provider": "gemini"}, config_path=cfg_path)
            self.assertEqual(load_config(cfg_path)["llm"]["api_key"], fixture_gemini)

            # Clear key explicitly
            pub3 = save_config({"clear_api_key": True}, config_path=cfg_path)
            self.assertFalse(pub3["llm"]["has_api_key"])
            self.assertEqual(load_config(cfg_path)["llm"]["api_key"], "")

    def test_saved_config_auto_wires_into_synthesize_resolve_llm_config(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            cfg_path = Path(td) / "config.json"
            save_config(
                {
                    "provider": "gemini",
                    "model": "gemini-3.8-flash",
                    "api_key": "AIzaSySavedKey9999",
                },
                config_path=cfg_path,
            )
            with patch.dict(os.environ, {CONFIG_PATH_ENV: str(cfg_path)}, clear=True):
                resolved_raw = resolve_saved_llm_config()
                self.assertIsNotNone(resolved_raw)
                assert resolved_raw is not None
                self.assertEqual(resolved_raw["provider"], "gemini")

                cfg = resolve_llm_config("auto", ollama_probe=lambda _: [])
                self.assertEqual(cfg.provider, "gemini")
                self.assertEqual(cfg.model, "gemini-3.8-flash")
                self.assertEqual(
                    cfg.base_url,
                    "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
                )
                self.assertEqual(cfg.api_key, "AIzaSySavedKey9999")

    def test_connection_probe_ollama_gemini_anthropic_and_errors(self) -> None:
        captured: list = []

        def fake_open(req, timeout=0):
            captured.append(req)
            if req.full_url.endswith("/api/tags"):
                return _FakeHTTPResponse({"models": [{"name": "qwen3:8b"}, {"name": "llama3.2:latest"}]})
            if req.full_url.endswith("/messages"):
                return _FakeHTTPResponse({"content": [{"type": "text", "text": "OK"}]})
            return _FakeHTTPResponse({"choices": [{"message": {"content": "OK"}}]})

        with tempfile.TemporaryDirectory() as td:
            cfg_path = Path(td) / "config.json"
            res_ol = test_llm_connection("ollama", "qwen3:8b", config_path=cfg_path, opener=fake_open)
            self.assertTrue(res_ol["ok"])
            self.assertIn("qwen3:8b", res_ol["message"])

            res_gem = test_llm_connection(
                "gemini",
                "gemini-3.8-flash",
                api_key="AIzaTestKey1234",
                config_path=cfg_path,
                opener=fake_open,
            )
            self.assertTrue(res_gem["ok"])
            self.assertEqual(captured[-1].get_header("Authorization"), "Bearer AIzaTestKey1234")

            res_ant = test_llm_connection(
                "anthropic",
                "claude-sonnet-5-5",
                api_key="sk-ant-test-5678",
                config_path=cfg_path,
                opener=fake_open,
            )
            self.assertTrue(res_ant["ok"])
            self.assertEqual(captured[-1].get_header("X-api-key"), "sk-ant-test-5678")

            # Missing required key returns ok=False cleanly without network call
            with patch.dict(os.environ, {}, clear=True):
                res_nokey = test_llm_connection("deepseek", config_path=cfg_path, opener=fake_open)
                self.assertFalse(res_nokey["ok"])
                self.assertIn("API key is required", res_nokey["message"])

            # HTTP 401 returns clean error without leaking API key
            def fail_401(req, timeout=0):
                raise HTTPError(
                    req.full_url,
                    401,
                    "Unauthorized",
                    hdrs=None,  # type: ignore[arg-type]
                    fp=io.BytesIO(b'{"error": {"message": "Invalid API key provided"}}'),
                )

            secret = "sk-super-secret-never-echo"
            res_err = test_llm_connection("openai", "gpt-6.2-sol", api_key=secret, config_path=cfg_path, opener=fail_401)
            self.assertFalse(res_err["ok"])
            self.assertIn("401", res_err["message"])
            self.assertNotIn(secret, res_err["message"])


class TestMultiLanguageBilingualMode(unittest.TestCase):
    def test_synthesize_and_export_japanese_and_monolingual(self) -> None:
        meta = {
            "source_platform": "rss",
            "episode_id": "ep_ja_001",
            "canonical_url": "https://example.com/ep_ja_001",
            "podcast": {"title": "Global AI Pod"},
            "episode": {"title": "Scaling Local Models", "duration_seconds": 600, "duration_formatted": "10:00"},
            "language": {"primary": "en", "is_bilingual": False},
        }
        transcript_raw = {
            "turns": [
                {"index": 1, "start": 0.0, "end": 8.0, "time": "00:00", "speaker": "Speaker 1", "text": "Welcome to Global AI Pod."},
                {"index": 2, "start": 8.5, "end": 18.0, "time": "00:08", "speaker": "Speaker 2", "text": "Local inference is now fast enough for everyone."},
            ]
        }
        captured_prompts: list[str] = []

        def fake_caller(_cfg, _sys, user_prompt, **_kw):
            captured_prompts.append(user_prompt)
            return json.dumps(
                {
                    "schema_version": "1.0",
                    "episode_id": "ep_ja_001",
                    "is_bilingual": True,
                    "target_language": "ja",
                    "speaker_map": {"Speaker 1": "Ken", "Speaker 2": "Yuki"},
                    "summary": {"text": "Local AI runs fast.", "translation": "ローカルAIは高速に動作します。"},
                    "takeaways": [{"text": "Edge inference is practical.", "translation": "エッジ推論は実用的です。"}],
                    "qas": [
                        {
                            "question": "Why run locally?",
                            "question_zh": "なぜローカルで実行するのか？",
                            "answer": "Privacy and zero API fees.",
                            "answer_zh": "プライバシーとAPI費用ゼロのためです。",
                        }
                    ],
                    "keywords": [
                        {
                            "term": "Quantization",
                            "term_zh": "量子化",
                            "description": "Reducing weight precision.",
                            "description_zh": "重み精度の削減。",
                        }
                    ],
                    "highlights": [
                        {
                            "time": "00:00:08",
                            "start": 8.5,
                            "speaker": "Yuki",
                            "text": "Local inference is now fast enough for everyone.",
                            "translation": "ローカル推論は誰にとっても十分高速になりました。",
                        }
                    ],
                    "mindmap": [
                        {
                            "title": "Part 1: Local AI",
                            "title_zh": "第1部：ローカルAI",
                            "chapters": [
                                {
                                    "title": "Edge Speed",
                                    "title_zh": "エッジ速度",
                                    "bullets": [{"text": "4-bit models fit in RAM", "translation": "4ビットモデルがRAMに収まる"}],
                                }
                            ],
                        }
                    ],
                    "chapters": [
                        {
                            "title": "Edge Speed",
                            "title_zh": "エッジ速度",
                            "time": "00:00:00",
                            "start": 0.0,
                            "summary": "Why local models are fast.",
                            "summary_zh": "ローカルモデルが高速な理由。",
                            "turns": [
                                {
                                    "speaker": "Ken",
                                    "time": "00:00:00",
                                    "start": 0.0,
                                    "end": 8.0,
                                    "text": "Welcome to Global AI Pod.",
                                    "translation": "Global AI Podへようこそ。",
                                },
                                {
                                    "speaker": "Yuki",
                                    "time": "00:00:08",
                                    "start": 8.5,
                                    "end": 18.0,
                                    "text": "Local inference is now fast enough for everyone.",
                                    "translation": "ローカル推論は誰にとっても十分高速になりました。",
                                },
                            ],
                        }
                    ],
                },
                ensure_ascii=False,
            )

        notes_ja = synthesize_notes(
            meta,
            "Shownotes",
            transcript_raw,
            llm="ollama:qwen3:8b",
            target_lang="ja",
            llm_caller=fake_caller,
        )
        self.assertTrue(notes_ja["is_bilingual"])
        self.assertEqual(notes_ja["target_language"], "ja")
        self.assertIn("Japanese (日本語)", captured_prompts[0])

        # Exporters dynamically use Japanese labels instead of hardcoded 中文 / ZH!
        obs_md = export_obsidian(meta, notes_ja)
        self.assertIn('target_language: "ja"', obs_md)
        self.assertIn("| Term | 日本語 | Description |", obs_md)
        self.assertIn("*(JA: 4ビットモデルがRAMに収まる)*", obs_md)

        html = export_standalone_html(meta, notes_ja)
        self.assertIn("Original + 日本語", html)
        self.assertIn(">日本語</button>", html)

        srt = export_srt(notes_ja)
        self.assertIn("Global AI Podへようこそ。", srt)

        # Backward compatibility with render_notion_md
        notion_md, _chunks, is_bi = render_document_and_chunks(meta, notes_ja)
        self.assertTrue(is_bi)
        self.assertIn("purple_bg", notion_md)
        self.assertIn("ローカルAIは高速に動作します。", notion_md)

        # target_lang="none" forces monolingual
        notes_mono = synthesize_notes(
            meta,
            "Shownotes",
            transcript_raw,
            llm="ollama:qwen3:8b",
            target_lang="none",
            llm_caller=fake_caller,
        )
        self.assertFalse(notes_mono["is_bilingual"])
        self.assertIsNone(notes_mono["target_language"])


class TestPodcastDiscoveryAndBrowser(unittest.TestCase):
    def test_search_podcasts_normalizes_and_dedups(self) -> None:
        captured_urls: list[str] = []

        def fake_open(req, timeout=0):
            captured_urls.append(req.full_url)
            return _FakeHTTPResponse(SAMPLE_ITUNES_RESPONSE)

        results = search_podcasts("Lex Fridman", country="us", limit=10, opener=fake_open)
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0]["title"], "Lex Fridman Podcast")
        self.assertEqual(results[0]["author"], "Lex Fridman")
        self.assertEqual(results[0]["feed_url"], "https://lexfridman.com/feed/podcast/")
        self.assertEqual(results[0]["artwork_url"], "https://cdn.example.com/lex600.jpg")
        self.assertEqual(results[0]["track_count"], 460)
        self.assertEqual(results[0]["genres"], ["Technology", "Science"])
        self.assertIn("media=podcast", captured_urls[0])
        self.assertIn("term=Lex+Fridman", captured_urls[0])

        with self.assertRaises(FeedError):
            search_podcasts("   ", opener=fake_open)

    def test_preview_feed_episodes_and_ssrf_protection(self) -> None:
        for bad_url in (
            "file:///etc/passwd",
            "http://localhost:8765/rss.xml",
            "http://127.0.0.1:8080/feed",
            "http://169.254.169.254/latest/meta-data/",
            "http://10.0.0.5/internal.rss",
        ):
            with self.assertRaises(FeedError):
                validate_public_feed_url(bad_url)

        preview = preview_feed_episodes(
            "https://feeds.acquired.fm/acquired.xml",
            limit=5,
            allow_private=True,
            fetch_fn=lambda _u: SAMPLE_DISCOVERY_RSS,
        )
        self.assertEqual(preview["title"], "Acquired")
        self.assertEqual(preview["artwork_url"], "https://cdn.example.com/acquired.jpg")
        self.assertIn("playbooks", preview["description"])
        self.assertEqual(len(preview["episodes"]), 2)
        ep0 = preview["episodes"][0]
        self.assertEqual(ep0["title"], "NVIDIA Part III: The Dawn of the AI Era")
        self.assertEqual(ep0["duration"], "04:01:05")
        self.assertEqual(ep0["audio_url"], "https://cdn.example.com/acq-nvidia-3.mp3")
        self.assertIn("CUDA", ep0["summary"])
        self.assertNotIn("<b>", ep0["summary"])

    def test_cli_search_and_target_lang_arguments(self) -> None:
        parser = cli.build_parser()
        a_search = parser.parse_args(["search", "Acquired", "--country", "us", "--limit", "5", "--json"])
        self.assertEqual(a_search.command, "search")
        self.assertEqual(a_search.query, "Acquired")
        self.assertEqual(a_search.limit, 5)
        self.assertTrue(a_search.as_json)

        a_run = parser.parse_args(["run", "https://example.com/ep", "--target-lang", "ja"])
        self.assertEqual(a_run.target_lang, "ja")

        a_syn = parser.parse_args(["synthesize", "episodes/ep1", "--target-lang", "ko"])
        self.assertEqual(a_syn.target_lang, "ko")

        a_watch = parser.parse_args(["watch", "--once", "--target-lang", "es"])
        self.assertEqual(a_watch.target_lang, "es")

        with patch("podcast_pipeline.feeds.search_podcasts", return_value=[{"title": "Acquired", "author": "Ben & David", "feed_url": "https://example.com/acq.xml", "track_count": 200, "genres": ["Business"]}]):
            rc = cli.main(["search", "Acquired", "--json"])
            self.assertEqual(rc, 0)


class TestV13SponsorSegmentsAndResources(unittest.TestCase):
    def test_sponsor_segments_and_resources_normalization_and_obsidian_export(self) -> None:
        meta = {
            "source_platform": "rss",
            "episode_id": "ep_v13_001",
            "canonical_url": "https://example.com/ep_v13_001",
            "podcast": {"title": "Systems Weekly"},
            "episode": {"title": "Building Local AI Pipelines", "duration_seconds": 2400, "duration_formatted": "40:00"},
            "language": {"primary": "en", "is_bilingual": False},
        }
        transcript_raw = {
            "turns": [
                {"index": 1, "start": 0.0, "end": 45.0, "time": "00:00", "speaker": "Speaker 1", "text": "Today's episode is sponsored by Acme Cloud."},
                {"index": 2, "start": 60.0, "end": 180.0, "time": "01:00", "speaker": "Speaker 2", "text": "Read Designing Data-Intensive Applications and try Ollama."},
            ]
        }
        captured_prompts: list[str] = []

        def fake_caller(_cfg, _sys, user_prompt, **_kw):
            captured_prompts.append(user_prompt)
            return json.dumps(
                {
                    "schema_version": "1.0",
                    "episode_id": "ep_v13_001",
                    "is_bilingual": False,
                    "summary": {"text": "Deep dive into local AI systems.", "translation": None},
                    "takeaways": [{"text": "Local inference cuts latency.", "translation": None}],
                    "qas": [],
                    "keywords": [],
                    "highlights": [],
                    "mindmap": [],
                    "sponsor_segments": [
                        {"start": 420.0, "end": 480.0, "label": "Mid-roll Ad"},
                        {"start": "00:00:00", "end": "00:00:45", "label": "Acme Cloud Sponsor"},
                        {"start": 100.0, "end": 90.0, "label": "Invalid Inverted Segment"},
                    ],
                    "resources": [
                        {
                            "title": "Designing Data-Intensive Applications",
                            "category": "books",
                            "context": "Referenced as the gold standard for storage engine design.",
                            "time": "00:01:05",
                            "start": 65.0,
                            "url": "https://dataintensive.net/",
                        },
                        {
                            "title": "Attention Is All You Need",
                            "category": "paper",
                            "context": "Foundational transformer architecture paper.",
                            "time": "00:12:10",
                            "url": None,
                        },
                        {
                            "title": "Ollama",
                            "category": "tool",
                            "context": "Runs local open-weight models on laptops.",
                            "start": 140,
                            "url": "https://ollama.com",
                        },
                    ],
                    "chapters": [
                        {
                            "title": "Intro & Systems",
                            "time": "00:00:00",
                            "start": 0.0,
                            "summary": "Overview.",
                            "turns": [
                                {"speaker": "Host", "time": "00:01:00", "start": 60.0, "end": 180.0, "text": "Read Designing Data-Intensive Applications."}
                            ],
                        }
                    ],
                },
                ensure_ascii=False,
            )

        notes = synthesize_notes(
            meta,
            "Shownotes",
            transcript_raw,
            llm="ollama:qwen3:8b",
            target_lang="none",
            llm_caller=fake_caller,
        )
        self.assertIn("sponsor_segments", captured_prompts[0])
        self.assertIn("resources", captured_prompts[0])

        # Sponsor segments sorted ascending and invalid inverted segment dropped
        self.assertEqual(len(notes["sponsor_segments"]), 2)
        self.assertEqual(notes["sponsor_segments"][0], {"start": 0.0, "end": 45.0, "label": "Acme Cloud Sponsor"})
        self.assertEqual(notes["sponsor_segments"][1], {"start": 420.0, "end": 480.0, "label": "Mid-roll Ad"})

        # Resources normalized with canonical categories & HH:MM:SS timestamps
        self.assertEqual(len(notes["resources"]), 3)
        self.assertEqual(notes["resources"][0]["category"], "Book")
        self.assertEqual(notes["resources"][1]["category"], "Paper")
        self.assertEqual(notes["resources"][1]["start"], 730.0)
        self.assertEqual(notes["resources"][2]["category"], "Tool")
        self.assertEqual(notes["resources"][2]["time"], "00:02:20")

        # Obsidian export renders `## Mentioned Books, Papers & Tools` with [[Title]] wiki-links!
        obs_md = export_obsidian(meta, notes)
        self.assertIn("## Mentioned Books, Papers & Tools", obs_md)
        self.assertIn("- **Book:** [[Designing Data-Intensive Applications]] (`00:01:05`) — Referenced as the gold standard for storage engine design. · [Link](https://dataintensive.net/)", obs_md)
        self.assertIn("- **Paper:** [[Attention Is All You Need]] (`00:12:10`)", obs_md)
        self.assertIn("- **Tool:** [[Ollama]] (`00:02:20`)", obs_md)

        # Backward compatibility with render_notion_md unaffected
        notion_md, _chunks, _bi = render_document_and_chunks(meta, notes)
        self.assertIn("## Summary", notion_md)


if __name__ == "__main__":
    unittest.main()
