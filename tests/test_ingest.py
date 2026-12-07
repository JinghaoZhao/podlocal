"""Unit tests for podcast_pipeline.schema and podcast_pipeline.ingest (offline + edge cases)."""

from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest

from podcast_pipeline.ingest import (
    IngestionError,
    _parse_rss_xml,
    _parse_xiaoyuzhou_html,
    canonicalize_url,
    detect_language_info,
    detect_platform,
    extract_chapters_from_shownotes,
    extract_speakers_from_shownotes,
    extract_url_from_text,
    ingest_local,
)
from podcast_pipeline.schema import (
    Chapter,
    EpisodeMetadata,
    HighlightItem,
    KeywordItem,
    PodwiseNotes,
    QAItem,
    TranscriptTurn,
    format_timestamp,
    parse_timestamp,
)


class TestSchemaAndTimestamps(unittest.TestCase):
    def test_timestamp_roundtrip(self) -> None:
        self.assertEqual(format_timestamp(0), "00:00")
        self.assertEqual(format_timestamp(173), "02:53")
        self.assertEqual(format_timestamp(3357), "55:57")
        self.assertEqual(format_timestamp(3661), "01:01:01")
        self.assertEqual(parse_timestamp("02:53"), 173)
        self.assertEqual(parse_timestamp("01:01:01"), 3661)
        self.assertEqual(parse_timestamp("3357"), 3357)

    def test_podwise_notes_roundtrip(self) -> None:
        notes = PodwiseNotes(
            episode_id="ep1",
            canonical_url="https://www.xiaoyuzhoufm.com/episode/ep1",
            title="Test Episode",
            podcast_title="Test Show",
            source_platform="xiaoyuzhou",
            duration_seconds=3357,
            duration_formatted="55:57",
            speakers=["麻花", "吕昌福"],
            one_line_summary="One-liner",
            summary="Full summary",
            summary_translated="English summary",
            takeaways=["Takeaway 1"],
            chapters=[Chapter(time="02:53", title="Ch 1", summary="Summary 1")],
            qas=[QAItem(question="Q?", answer="A.", question_speaker="麻花", answer_speaker="吕昌福")],
            highlights=[HighlightItem(time="10:04", content="Quote", speaker="吕昌福")],
            keywords=[KeywordItem(key="DTC", desc="Direct-to-Consumer")],
            mindmap_markdown="- Test Episode\n  - Ch 1",
            transcript=[
                TranscriptTurn(
                    index=0,
                    start=12.4,
                    end=25.0,
                    speaker="麻花",
                    text="大家好",
                    translation="Hello everyone",
                    translation_language="en",
                )
            ],
        )
        restored = PodwiseNotes.from_dict(notes.to_dict())
        self.assertEqual(restored.episode_id, "ep1")
        self.assertEqual(restored.chapters[0].start_seconds, 173.0)
        self.assertEqual(restored.transcript[0].time, "00:12")
        self.assertEqual(restored.transcript[0].content, "大家好")
        self.assertEqual(restored.transcript[0].translation, "Hello everyone")

    def test_metadata_json_save_and_load_roundtrip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            meta_path = Path(tmp) / "metadata.json"
            sample = {
                "schema_version": "1.0",
                "source_platform": "xiaoyuzhou",
                "episode_id": "abcdef0123456789abcdef01",
                "canonical_url": "https://www.xiaoyuzhoufm.com/episode/abcdef0123456789abcdef01",
                "podcast": {"title": "Sample Show", "author": "Host A"},
                "episode": {"title": "E01 Sample Episode", "duration_seconds": 1800},
                "language": {"primary": "zh-CN", "has_code_switching": True},
                "speakers_from_shownotes": [
                    {"name": "Host A", "role": "host"},
                    {"name": "Guest B", "role": "guest"},
                ],
                "chapters_from_shownotes": [
                    {"time": "02:53", "start_seconds": 173, "title": "Opening"},
                ],
                "audio": {"url": "https://example.com/audio.mp3", "format": "mp3"},
            }
            meta_path.write_text(json.dumps(sample, ensure_ascii=False), encoding="utf-8")
            meta = EpisodeMetadata.load_json(meta_path)
            self.assertEqual(meta.episode_id, "abcdef0123456789abcdef01")
            self.assertEqual(meta.show_title, "Sample Show")
            self.assertEqual(len(meta.chapters_from_shownotes), 1)
            self.assertEqual(meta.speaker_names, ["Host A", "Guest B"])


class TestUrlRoutingAndCanonicalization(unittest.TestCase):
    def test_extract_url_from_chinese_share_copy(self) -> None:
        share_text = (
            "我推荐了《示例播客》的这期节目【E01｜示例标题】"
            "https://www.xiaoyuzhoufm.com/episode/abcdef0123456789abcdef01?s=eyJ1IjogIjAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMCJ9，"
            "快来听吧！"
        )
        url = extract_url_from_text(share_text)
        self.assertTrue(url.startswith("https://www.xiaoyuzhoufm.com/episode/abcdef0123456789abcdef01"))
        platform, canon = detect_platform(share_text)
        self.assertEqual(platform, "xiaoyuzhou")
        self.assertEqual(canon, "https://www.xiaoyuzhoufm.com/episode/abcdef0123456789abcdef01")

    def test_canonicalize_platforms(self) -> None:
        self.assertEqual(
            canonicalize_url("https://podcasts.apple.com/cn/podcast/foo/id123456?i=1000999&uo=4&utm_source=x"),
            "https://podcasts.apple.com/cn/podcast/foo/id123456?i=1000999",
        )
        self.assertEqual(
            canonicalize_url("https://youtu.be/dQw4w9WgXcQ?si=abc123&t=42"),
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
        )
        self.assertEqual(
            canonicalize_url("https://www.youtube.com/live/abcDEF_1234?feature=share"),
            "https://www.youtube.com/watch?v=abcDEF_1234",
        )
        self.assertEqual(
            canonicalize_url("https://open.spotify.com/episode/7makk4oTQel546B0PZlDM5?si=secret123"),
            "https://open.spotify.com/episode/7makk4oTQel546B0PZlDM5",
        )


class TestParsersAndEdgeCases(unittest.TestCase):
    def test_xiaoyuzhou_private_episode_rejected(self) -> None:
        fake_next = {
            "props": {
                "pageProps": {
                    "episode": {
                        "eid": "abcdef1234567890abcd1234",
                        "title": "Paid Ep",
                        "payType": "PAY_EPISODE",
                        "isPrivateMedia": True,
                        "podcast": {"title": "Paid Show"},
                    }
                }
            }
        }
        html = f'<script id="__NEXT_DATA__" type="application/json">{json.dumps(fake_next)}</script>'
        with self.assertRaises(IngestionError):
            _parse_xiaoyuzhou_html(html, "https://www.xiaoyuzhoufm.com/episode/abcdef1234567890abcd1234")

    def test_xiaoyuzhou_og_fallback(self) -> None:
        html = """
        <html><head>
          <meta property="og:title" content="Fallback Ep"/>
          <meta property="og:description" content="01:10 First topic\n05:20 Second topic"/>
          <meta property="og:audio" content="https://media.xyzcdn.net/test.m4a"/>
          <meta property="og:image" content="https://image.xyzcdn.net/cover.jpg"/>
        </head></html>
        """
        meta, _ = _parse_xiaoyuzhou_html(html, "https://www.xiaoyuzhoufm.com/episode/abcdef1234567890abcd1234")
        self.assertEqual(meta.episode.title, "Fallback Ep")
        self.assertEqual(meta.audio.url, "https://media.xyzcdn.net/test.m4a")
        self.assertEqual(meta.audio.format, "m4a")
        self.assertEqual(len(meta.chapters_from_shownotes), 2)

    def test_rss_xml_parser_with_podcast20(self) -> None:
        rss = """<?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"
             xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"
             xmlns:podcast="https://podcastindex.org/namespace/1.0">
          <channel>
            <title>AI Deep Dive</title>
            <itunes:author>Jane Doe</itunes:author>
            <language>en-us</language>
            <item>
              <title>Ep 42: Scaling Laws and Hardware</title>
              <guid>guid-42</guid>
              <pubDate>Wed, 02 Dec 2026 10:00:00 GMT</pubDate>
              <itunes:duration>01:05:30</itunes:duration>
              <description>00:00 Intro\n12:30 GPU Clusters\n45:00 Future</description>
              <enclosure url="https://cdn.example.com/ep42.mp3" length="50000000" type="audio/mpeg"/>
              <podcast:person role="host">Jane Doe</podcast:person>
              <podcast:person role="guest">Alex Smith</podcast:person>
            </item>
          </channel>
        </rss>"""
        meta, _ = _parse_rss_xml(rss, "https://example.com/feed.xml")
        self.assertEqual(meta.podcast.title, "AI Deep Dive")
        self.assertEqual(meta.episode.duration_seconds, 3930)
        self.assertEqual(meta.episode.duration_formatted, "01:05:30")
        self.assertEqual(meta.speaker_names, ["Jane Doe", "Alex Smith"])
        self.assertEqual(len(meta.chapters_from_shownotes), 3)
        self.assertEqual(meta.language.primary, "en")

    def test_speaker_and_chapter_extraction_zh(self) -> None:
        shownotes = (
            "【主播】\n"
            "麻花，《消费101》主播\n"
            "【嘉宾】\n"
            "吕昌福，资深服装零售品牌顾问\n"
            "【你将听到】\n"
            "02:53 服装倍率，4-5倍起价\n"
            "25:22 安踏的DTC改造\n"
            "Special Guest: 吕昌福.\n"
        )
        speakers = extract_speakers_from_shownotes(shownotes, [{"nickname": "是麻花呀"}])
        self.assertEqual([s.name for s in speakers], ["麻花", "吕昌福"])
        self.assertEqual(speakers[0].role, "host")
        self.assertEqual(speakers[1].role, "guest")
        chapters = extract_chapters_from_shownotes("", shownotes)
        self.assertEqual(len(chapters), 2)
        self.assertEqual(chapters[0].start_seconds, 173)

    def test_language_detection(self) -> None:
        zh_info = detect_language_info(
            "E08｜商场衣服越来越贵，服装生意到底怎么了？",
            "除了优衣库、ZARA、Shein、DTC、CC&DD、Macy's 之外，线下服装经销体系正在变化。",
        )
        self.assertEqual(zh_info.primary, "zh-CN")
        self.assertTrue(zh_info.has_code_switching)

    def test_local_ingest_dry_run_synthetic_wav(self) -> None:
        import wave

        with tempfile.TemporaryDirectory() as tmp:
            wav_path = Path(tmp) / "sample.wav"
            with wave.open(str(wav_path), "wb") as wf:
                wf.setnchannels(1)
                wf.setsampwidth(2)
                wf.setframerate(16000)
                wf.writeframes(b"\x00\x00" * 16000)  # 1 second of silence
            meta, _ = ingest_local(str(wav_path), output_root=Path(tmp) / "out", dry_run=True)
            self.assertEqual(meta.source_platform, "local")
            self.assertGreater(meta.audio.local_size_bytes or 0, 0)


if __name__ == "__main__":
    unittest.main()
