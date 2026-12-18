"""Offline unit tests for PodLocal v0.4.0 International Multi-Platform Inputs & Outputs.

Covers (zero network, pure stdlib):
- URL routing & 4-layer HTML/JSON-LD/OG/RSS extraction for Overcast, Pocket Casts,
  Castro, Substack (public + paywalled), Transistor, Buzzsprout, Podbean, Castbox,
  Snipd, and Generic Web Podcast pages (with SSRF guard).
- International PKM & Study Exporters: `markdown` (clean universal GFM), `logseq`,
  `anki` (Anki 2.1.54+ TSV), `tana` (`%%tana%%`), `readwise-csv`, and `readwise-api`
  (mocked HTTP POST + `<=100`-highlight batching).
- Unified CLI `podlocal export --format ...` & `--format all-pkm`.
"""

from __future__ import annotations

import csv
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from podcast_pipeline import cli
from podcast_pipeline.exporters import (
    READWISE_MAX_HIGHLIGHTS_PER_BATCH,
    build_readwise_highlights,
    export_anki_tsv,
    export_clean_markdown,
    export_logseq,
    export_readwise_api,
    export_readwise_csv,
    export_tana,
)
from podcast_pipeline.ingest import (
    IngestionError,
    _parse_iso8601_duration,
    _parse_web_podcast_html,
    detect_platform,
    ingest_web_episode,
)


def _sample_meta() -> dict:
    return {
        "schema_version": "1.0",
        "source_platform": "overcast",
        "episode_id": "overcast_abc123def456",
        "canonical_url": "https://overcast.fm/+AbCdEfGhI",
        "podcast": {"title": "Hard Fork", "cover_url": "https://example.com/hardfork.jpg"},
        "episode": {
            "title": "AI Agents & <Local> Audio",
            "pub_date_utc": "2026-04-02T09:00:00Z",
            "duration_seconds": 3620,
            "duration_formatted": "01:00:20",
            "cover_url": "https://example.com/ep_cover.jpg",
        },
        "language": {"primary": "en", "is_bilingual": True},
        "speakers_from_shownotes": [
            {"role": "host", "name": "Kevin Roose"},
            {"role": "host", "name": "Casey Newton"},
        ],
        "audio": {"url": "https://cdn.example.com/hardfork.mp3"},
    }


def _sample_notes() -> dict:
    return {
        "schema_version": "1.0",
        "episode_id": "overcast_abc123def456",
        "is_bilingual": True,
        "target_language": "ja",
        "speaker_map": {"Speaker 1": "Kevin Roose", "Speaker 2": "Casey Newton"},
        "summary": {
            "text": "Local AI audio pipelines now run offline on laptops.\n\nNo cloud subscriptions needed.",
            "translation": "ローカルAI音声パイプラインがノートPCでオフライン動作するようになりました。",
        },
        "takeaways": [
            {"text": "Local transcription eliminates per-minute SaaS fees.", "translation": "ローカル文字起こしで従量課金を削減できます。"},
            {"text": "Bilingual study cards accelerate language immersion.", "translation": "バイリンガル学習カードで語学学習が加速します。"},
        ],
        "qas": [
            {
                "question": "Why export to Anki & Readwise?",
                "question_zh": "なぜAnkiやReadwiseにエクスポートするのか？",
                "answer": "Spaced repetition turns passive listening into permanent recall.",
                "answer_zh": "間隔反復により受動的な聴取を長期記憶に変えられます。",
            }
        ],
        "keywords": [
            {
                "term": "Diarization",
                "term_zh": "話者分離",
                "description": "Splitting an audio stream by speaker identity.",
                "description_zh": "音声ストリームを話者ごとに分割する技術。",
            }
        ],
        "highlights": [
            {
                "time": "00:14:22",
                "start": 862.0,
                "speaker": "Kevin Roose",
                "text": "Podcasts are the last unindexed frontier of personal knowledge.",
                "translation": "ポッドキャストは個人知識の最後の未整理フロンティアです。",
            }
        ],
        "mindmap": [
            {
                "title": "Part 1: Local Audio",
                "title_zh": "第1部：ローカル音声",
                "chapters": [
                    {
                        "title": "Zero-Cloud Pipeline",
                        "title_zh": "ゼロクラウド構成",
                        "bullets": [
                            {"text": "Runs 100% locally", "translation": "100%ローカルで動作"},
                        ],
                    }
                ],
            }
        ],
        "chapters": [
            {
                "title": "Opening & Demo",
                "title_zh": "オープニング",
                "time": "00:00:00",
                "start": 0.0,
                "summary": "Why local podcast tooling matters.",
                "summary_zh": "ローカル播客ツールが重要な理由。",
                "turns": [
                    {
                        "speaker": "Kevin Roose",
                        "time": "00:00:05",
                        "start": 5.0,
                        "end": 15.0,
                        "text": "Welcome back to Hard Fork!",
                        "translation": "Hard Forkへようこそ！",
                    }
                ],
            }
        ],
    }


class TestInternationalInputResolvers(unittest.TestCase):
    def test_detect_platform_international_routes(self) -> None:
        cases = [
            ("https://overcast.fm/+AbCdEfGhI", "overcast"),
            ("https://pca.st/abc12345", "pocket_casts"),
            ("https://pocketcasts.com/podcast/acquired/123/ep/456", "pocket_casts"),
            ("https://castro.fm/episode/xyz789", "castro"),
            ("https://stratechery.substack.com/p/sharp-tech-episode-1", "substack"),
            ("https://stratechery.substack.com/feed", "rss"),
            ("https://share.transistor.fm/s/12345678", "transistor"),
            ("https://myshow.buzzsprout.com/12345/67890-my-episode", "buzzsprout"),
            ("https://myshow.podbean.com/e/episode-1/", "podbean"),
            ("https://castbox.fm/episode/My-Ep-id123-id456", "castbox"),
            ("https://share.snipd.com/episode/abc-def", "snipd"),
            ("https://example.org/podcasts/episode-42", "web_episode"),
            ("https://feeds.example.org/podcast.xml", "rss"),
        ]
        for url, expected in cases:
            platform, _canon = detect_platform(url)
            self.assertEqual(platform, expected, f"URL {url} routed to {platform}, expected {expected}")

    def test_overcast_html_audio_fragment_and_title_split(self) -> None:
        html = """<!doctype html>
        <html><head>
          <meta property="og:title" content="The Future of Local AI — Accidental Tech Podcast" />
          <meta property="og:description" content="00:00 Intro\n12:34 Local Models" />
          <meta property="og:image" content="https://overcast.fm/art/atp.jpg" />
        </head><body>
          <audio id="audioplayer">
            <source src="https://traffic.libsyn.com/atp/ep600.mp3#t=312" type="audio/mpeg" />
          </audio>
        </body></html>"""
        meta, shownotes, rss = _parse_web_podcast_html(html, "https://overcast.fm/+AAABBB", platform="overcast")
        self.assertIsNotNone(meta)
        assert meta is not None
        self.assertEqual(meta.source_platform, "overcast")
        self.assertEqual(meta.episode.title, "The Future of Local AI")
        self.assertEqual(meta.podcast.title, "Accidental Tech Podcast")
        self.assertEqual(meta.audio.url, "https://traffic.libsyn.com/atp/ep600.mp3")
        self.assertEqual(len(meta.chapters_from_shownotes), 2)
        self.assertIsNone(rss)
        self.assertIn("Local Models", shownotes)

    def test_pocket_casts_og_audio_and_castro_audio_tag(self) -> None:
        pca_html = """<html><head>
          <meta property="og:title" content="Scaling Laws" />
          <meta property="og:site_name" content="Pocket Casts" />
          <meta property="og:audio:secure_url" content="https://cdn.example.com/scaling.mp3" />
          <meta property="og:image" content="https://cdn.example.com/art.jpg" />
          <meta property="og:description" content="Deep dive into scaling laws." />
        </head></html>"""
        meta_pca, _, _ = _parse_web_podcast_html(pca_html, "https://pca.st/abc123", platform="pocket_casts")
        self.assertIsNotNone(meta_pca)
        assert meta_pca is not None
        self.assertEqual(meta_pca.audio.url, "https://cdn.example.com/scaling.mp3")
        self.assertEqual(meta_pca.episode.title, "Scaling Laws")

        castro_html = """<html><head>
          <meta property="og:title" content="Design Systems" />
          <meta property="og:description" content="Talk about UI craft." />
        </head><body><audio src="/media/ep12.m4a#t=45"></audio></body></html>"""
        meta_c, _, _ = _parse_web_podcast_html(castro_html, "https://castro.fm/episode/ep12", platform="castro")
        self.assertIsNotNone(meta_c)
        assert meta_c is not None
        self.assertEqual(meta_c.audio.url, "https://castro.fm/media/ep12.m4a")
        self.assertEqual(meta_c.audio.format, "m4a")

    def test_jsonld_graph_podcast_episode_and_iso8601_duration(self) -> None:
        self.assertEqual(_parse_iso8601_duration("PT1H23M45S"), 5025)
        self.assertEqual(_parse_iso8601_duration("PT42M10S"), 2530)

        ld = {
            "@context": "https://schema.org",
            "@graph": [
                {"@type": "WebPage", "name": "Ignore Me"},
                {
                    "@type": "PodcastEpisode",
                    "name": "Transistor Deep Dive",
                    "description": "Inside independent podcast hosting.",
                    "datePublished": "2026-03-10T10:00:00Z",
                    "duration": "PT1H05M30S",
                    "partOfSeries": {"@type": "PodcastSeries", "name": "Build Your SaaS"},
                    "associatedMedia": {
                        "@type": "MediaObject",
                        "contentUrl": "https://media.transistor.fm/abc/ep99.mp3",
                        "encodingFormat": "audio/mpeg",
                    },
                    "image": {"url": "https://images.transistor.fm/cover.png"},
                },
            ],
        }
        html = f'<html><head><script type="application/ld+json">{json.dumps(ld)}</script></head></html>'
        meta, _, _ = _parse_web_podcast_html(html, "https://share.transistor.fm/s/ep99", platform="transistor")
        self.assertIsNotNone(meta)
        assert meta is not None
        self.assertEqual(meta.episode.title, "Transistor Deep Dive")
        self.assertEqual(meta.podcast.title, "Build Your SaaS")
        self.assertEqual(meta.episode.duration_seconds, 3930)
        self.assertEqual(meta.audio.url, "https://media.transistor.fm/abc/ep99.mp3")
        self.assertEqual(meta.episode.cover_url, "https://images.transistor.fm/cover.png")

    def test_substack_inline_audio_paywall_and_rss_fallback(self) -> None:
        sub_ok = '<html><head><meta property="og:title" content="Sharp Tech #10"/></head><script>window._preloads={"podcast_url":"https:\\/\\/api.substack.com\\/feed\\/podcast\\/ep10.mp3"};</script></html>'
        meta, _, _ = _parse_web_podcast_html(sub_ok, "https://example.substack.com/p/sharp-10", platform="substack")
        self.assertIsNotNone(meta)
        assert meta is not None
        self.assertEqual(meta.audio.url, "https://api.substack.com/feed/podcast/ep10.mp3")

        sub_paid = '<html><head><meta property="og:title" content="Members Only"/></head><script>{"audience":"only_paid"}</script></html>'
        with self.assertRaises(IngestionError) as ctx:
            _parse_web_podcast_html(sub_paid, "https://example.substack.com/p/paid-ep", platform="substack")
        self.assertIn("subscriber-only", str(ctx.exception))

        # RSS <link rel="alternate"> fallback via ingest_web_episode + SSRF guard
        with self.assertRaises(IngestionError):
            ingest_web_episode("http://127.0.0.1:8080/internal", dry_run=True)

        page_with_rss = """<html><head>
          <meta property="og:title" content="Found Via RSS"/>
          <link rel="alternate" type="application/rss+xml" href="https://example.org/feed.xml" />
        </head></html>"""
        rss_xml = """<?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel><title>Indie Pod</title>
          <item>
            <title>Found Via RSS</title>
            <guid>rss-1</guid>
            <enclosure url="https://cdn.example.org/found.mp3" type="audio/mpeg" length="1234"/>
          </item>
        </channel></rss>"""

        def fake_fetch(url: str):
            if url.endswith("feed.xml"):
                return rss_xml, {"content-type": "application/rss+xml"}, url
            return page_with_rss, {"content-type": "text/html"}, url

        with tempfile.TemporaryDirectory() as td:
            meta_fb, _ = ingest_web_episode(
                "https://example.org/episodes/found",
                output_root=Path(td),
                dry_run=True,
                allow_private=True,
                fetch_fn=fake_fetch,
            )
            self.assertEqual(meta_fb.episode.title, "Found Via RSS")
            self.assertEqual(meta_fb.audio.url, "https://cdn.example.org/found.mp3")


class TestInternationalExporters(unittest.TestCase):
    def test_clean_markdown_logseq_anki_tana_readwise_csv(self) -> None:
        meta = _sample_meta()
        notes = _sample_notes()

        # 1. Universal Clean Markdown
        clean_md = export_clean_markdown(meta, notes)
        self.assertFalse(clean_md.startswith("---\n"))
        self.assertNotIn("> [!", clean_md)
        self.assertNotIn("[[Diarization]]", clean_md)
        self.assertNotIn("purple_bg", clean_md)
        self.assertIn("# AI Agents & <Local> Audio", clean_md)
        self.assertIn("| **Diarization** | 話者分離 |", clean_md)

        # 2. Logseq Outliner Markdown
        logseq_md = export_logseq(meta, notes)
        self.assertFalse(logseq_md.startswith("---\n"))
        self.assertIn("type:: [[Podcast]]", logseq_md)
        self.assertIn("podcast:: [[Hard Fork]]", logseq_md)
        self.assertIn("speakers:: [[Kevin Roose]], [[Casey Newton]]", logseq_md)
        self.assertIn("- ## Transcript\n  collapsed:: true", logseq_md)

        # 3. Anki Flashcards TSV
        anki = export_anki_tsv(meta, notes)
        lines = [ln for ln in anki.splitlines() if ln.strip()]
        self.assertEqual(lines[0], "#separator:tab")
        self.assertEqual(lines[1], "#html:true")
        self.assertEqual(lines[2], "#tags column:3")
        self.assertTrue(lines[3].startswith("#deck:PodLocal::Hard Fork"))
        card_rows = [ln for ln in lines if not ln.startswith("#")]
        self.assertEqual(len(card_rows), 3)  # 1 glossary + 1 Q&A + 1 bilingual highlight
        for row in card_rows:
            cols = row.split("\t")
            self.assertEqual(len(cols), 3, f"Expected 3 TSV columns: {row!r}")
        self.assertIn("podlocal glossary hard_fork", card_rows[0])
        self.assertIn("podlocal qa hard_fork", card_rows[1])
        self.assertIn("podlocal highlight bilingual ja hard_fork", card_rows[2])
        # Raw `<Local>` escaped in HTML card
        self.assertIn("&lt;Local&gt;", card_rows[2])

        # 4. Tana Paste
        tana = export_tana(meta, notes)
        self.assertTrue(tana.startswith("%%tana%%\n- AI Agents & <Local> Audio #podcast\n"))
        self.assertIn("  - Podcast:: [[Hard Fork]]", tana)
        self.assertIn("  - Speakers::\n    - [[Kevin Roose]]\n    - [[Casey Newton]]", tana)
        self.assertIn("  - Highlights", tana)
        # No bare non-indented multiline breaks after %%tana%% header
        for ln in tana.splitlines()[2:]:
            self.assertTrue(ln.lstrip().startswith("- "), f"Malformed Tana node line: {ln!r}")

        # 5. Readwise CSV
        rw_csv = export_readwise_csv(meta, notes)
        rows = list(csv.reader(io.StringIO(rw_csv)))
        self.assertEqual(rows[0], ["Highlight", "Title", "Author", "URL", "Note", "Location", "Location Type"])
        self.assertGreaterEqual(len(rows), 4)  # header + summary + highlight + 2 takeaways
        hl_row = next(r for r in rows[1:] if r[6] == "time_offset")
        self.assertEqual(hl_row[5], "862")
        self.assertIn("Podcasts are the last unindexed frontier", hl_row[0])

    def test_readwise_api_batching_and_token_guard(self) -> None:
        meta = _sample_meta()
        notes = _sample_notes()
        # Inflate takeaways so total highlights > 100 to exercise batching
        notes["takeaways"] = [{"text": f"Takeaway #{i}", "translation": None} for i in range(115)]

        records = build_readwise_highlights(meta, notes)
        self.assertGreater(len(records), READWISE_MAX_HIGHLIGHTS_PER_BATCH)

        sent_batches: list[int] = []
        dummy_rw = "mock-" + "rw"

        def fake_rw_post(token: str, payload: dict) -> dict:
            self.assertEqual(token, dummy_rw)
            hs = payload["highlights"]
            self.assertLessEqual(len(hs), READWISE_MAX_HIGHLIGHTS_PER_BATCH)
            self.assertEqual(hs[0]["category"], "podcasts")
            self.assertEqual(hs[0]["source_type"], "podlocal")
            sent_batches.append(len(hs))
            return {"status": "ok"}

        res = export_readwise_api(meta, notes, token=dummy_rw, request_fn=fake_rw_post)
        self.assertEqual(res["batches"], 2)
        self.assertEqual(sum(sent_batches), len(records))

        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(ValueError):
                export_readwise_api(meta, notes)

    def test_cli_export_all_pkm_formats(self) -> None:
        self.assertEqual(
            cli.parse_export_formats("markdown,logseq,anki,readwise-csv,tana"),
            ["markdown", "logseq", "anki", "readwise-csv", "tana"],
        )
        self.assertEqual(len(cli.parse_export_formats("all-pkm")), 10)

        with tempfile.TemporaryDirectory() as td:
            ep_dir = Path(td)
            (ep_dir / "metadata.json").write_text(json.dumps(_sample_meta()), encoding="utf-8")
            (ep_dir / "notes.json").write_text(json.dumps(_sample_notes()), encoding="utf-8")

            rc = cli.main(["export", str(ep_dir), "--format", "all-pkm"])
            self.assertEqual(rc, 0)
            for fname in (
                "obsidian.md",
                "final_podwise.md",
                "transcript.srt",
                "transcript.vtt",
                "reader.html",
                "notes.md",
                "logseq.md",
                "anki_flashcards.tsv",
                "readwise.csv",
                "tana_paste.txt",
            ):
                p = ep_dir / fname
                self.assertTrue(p.exists() and p.stat().st_size > 50, f"Missing or empty {fname}")


if __name__ == "__main__":
    unittest.main()
