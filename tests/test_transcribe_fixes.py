"""Unit tests for desktop transcription fixes: audio extensions, code-switching hints,
RSS <podcast:transcript> fast-path, MLX diarization graceful fallback, and cloud ASR fallback.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

from podcast_pipeline.ingest import _parse_rss_xml
from podcast_pipeline.transcribe import (
    TranscriptTurn,
    _extract_metadata_hints,
    _find_episode_audio_file,
    parse_rss_transcript_content,
    resolve_asr_backend,
    run_transcription_pipeline,
)


class TestDesktopTranscribeFixes(unittest.TestCase):
    def test_find_episode_audio_file_supports_all_ingest_extensions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            ep_dir = Path(tmp)
            opus_file = ep_dir / "audio.opus"
            opus_file.write_bytes(b"fake-opus")
            found = _find_episode_audio_file(ep_dir, {})
            self.assertEqual(found, opus_file)

        with tempfile.TemporaryDirectory() as tmp:
            ep_dir = Path(tmp)
            webm_file = ep_dir / "custom_episode.webm"
            webm_file.write_bytes(b"fake-webm")
            found = _find_episode_audio_file(ep_dir, {})
            self.assertEqual(found, webm_file)

    def test_extract_metadata_hints_code_switching_and_multilingual(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            ep_dir = Path(tmp)
            # Bilingual / code-switching episode should NOT lock language
            (ep_dir / "metadata.json").write_text(
                json.dumps(
                    {
                        "language": {
                            "primary": "zh-CN",
                            "is_bilingual": False,
                            "has_code_switching": True,
                        },
                        "speakers_from_shownotes": [{"name": "A"}, {"name": "B"}],
                    }
                ),
                encoding="utf-8",
            )
            num_spk, lang, _ = _extract_metadata_hints(ep_dir)
            self.assertEqual(num_spk, 2)
            self.assertIsNone(lang)

            # Pure Japanese episode should pass Japanese hint
            (ep_dir / "metadata.json").write_text(
                json.dumps(
                    {
                        "language": {
                            "primary": "ja-JP",
                            "is_bilingual": False,
                            "has_code_switching": False,
                        }
                    }
                ),
                encoding="utf-8",
            )
            _, lang_ja, _ = _extract_metadata_hints(ep_dir)
            self.assertEqual(lang_ja, "Japanese")

    def test_rss_xml_parses_best_podcast_transcript_tag(self) -> None:
        xml = """<?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">
          <channel>
            <title>Test Tech Show</title>
            <item>
              <title>Episode 1: Local AI</title>
              <guid>ep-1</guid>
              <enclosure url="https://example.com/ep1.mp3" type="audio/mpeg" length="12345" />
              <podcast:transcript url="https://example.com/ep1.txt" type="text/plain" />
              <podcast:transcript url="https://example.com/ep1.vtt" type="text/vtt" />
              <podcast:transcript url="https://example.com/ep1.json" type="application/json" />
            </item>
          </channel>
        </rss>"""
        meta, _ = _parse_rss_xml(xml, feed_url="https://example.com/feed.xml")
        self.assertTrue(meta.episode.is_transcript_enabled)
        self.assertEqual(meta.episode.transcript_url, "https://example.com/ep1.json")
        self.assertEqual(meta.episode.transcript_type, "application/json")

    def test_parse_rss_transcript_json_and_vtt(self) -> None:
        payload = json.dumps(
            {
                "segments": [
                    {"startTime": 0.0, "endTime": 5.5, "speaker": "Maya", "body": "Welcome to the show."},
                    {"startTime": 6.0, "endTime": 14.0, "speaker": "Alex", "body": "Thanks for having me!"},
                ]
            }
        ).encode("utf-8")
        turns = parse_rss_transcript_content(payload, url="https://example.com/ep.json", mime_type="application/json")
        self.assertEqual(len(turns), 2)
        self.assertEqual(turns[0].speaker, "Maya")
        self.assertEqual(turns[1].speaker, "Alex")

        vtt = (
            "WEBVTT\n\n"
            "00:00:01.000 --> 00:00:04.500\n"
            "<v Host>Hello everyone!\n\n"
            "00:00:05.000 --> 00:00:09.000\n"
            "<v Guest>Glad to be here.\n"
        ).encode("utf-8")
        vtt_turns = parse_rss_transcript_content(vtt, url="https://example.com/ep.vtt", mime_type="text/vtt")
        self.assertEqual(len(vtt_turns), 2)
        self.assertEqual(vtt_turns[0].speaker, "Host")
        self.assertEqual(vtt_turns[0].text, "Hello everyone!")
        self.assertEqual(vtt_turns[1].speaker, "Guest")

    def test_rss_transcript_fast_path_in_pipeline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            ep_dir = Path(tmp)
            (ep_dir / "metadata.json").write_text(
                json.dumps(
                    {
                        "episode_id": "ep_rss_fast",
                        "podcast": {"title": "Signal"},
                        "episode": {
                            "title": "Fast Transcript",
                            "duration_seconds": 120,
                            "transcript_url": "https://example.com/ep.vtt",
                            "transcript_type": "text/vtt",
                        },
                    }
                ),
                encoding="utf-8",
            )
            fake_turns = [
                TranscriptTurn(
                    index=1,
                    start=0.0,
                    end=10.0,
                    time="00:00",
                    speaker="Host",
                    text="Official RSS transcript works without heavy ASR.",
                    language="en",
                )
            ]
            with patch("podcast_pipeline.transcribe.fetch_rss_transcript", return_value=fake_turns):
                res = run_transcription_pipeline(ep_dir, verbose=False)
            self.assertEqual(res["models"]["asr_backend"], "rss-transcript")
            self.assertEqual(res["turn_count"], 1)
            self.assertTrue((ep_dir / "transcript_raw.json").is_file())
            self.assertTrue((ep_dir / "transcript_raw.md").is_file())

    def test_mlx_gracefully_degrades_when_diarization_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            ep_dir = Path(tmp)
            audio_file = ep_dir / "audio.opus"
            audio_file.write_bytes(b"fake")
            wav_file = ep_dir / "audio_16k.wav"
            wav_file.write_bytes(b"RIFF")

            class _FakeAudioInfo:
                duration_seconds = 10.0
                sample_rate = 16000

            fake_waveform = np.zeros(16000 * 10, dtype=np.float32)

            with (
                patch("podcast_pipeline.transcribe.resolve_asr_backend", return_value="mlx"),
                patch("podcast_pipeline.transcribe.normalize_to_wav", return_value=wav_file),
                patch("podcast_pipeline.transcribe.probe_audio", return_value=_FakeAudioInfo()),
                patch("podcast_pipeline.transcribe.diarize_audio", side_effect=RuntimeError("offline")),
                patch("podcast_pipeline.transcribe.load_wav_mono_float32", return_value=(fake_waveform, 16000)),
                patch("podcast_pipeline.transcribe._transcribe_plans_batched", return_value=(["Fallback works"], ["en"])),
                patch.dict("sys.modules", {"mlx_audio": unittest.mock.MagicMock(), "mlx_audio.stt": unittest.mock.MagicMock()}),
            ):
                res = run_transcription_pipeline(ep_dir, prefer_rss_transcript=False, verbose=False)
            self.assertEqual(res["models"]["diarization"], "none")
            self.assertEqual(res["turn_count"], 1)
            self.assertEqual(res["turns"][0]["speaker"], "Speaker 1")
            self.assertEqual(res["turns"][0]["text"], "Fallback works")

    def test_resolve_asr_backend_falls_back_to_cloud_when_no_local_asr(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cfg_path = Path(tmp) / "config.json"
            with (
                patch("importlib.util.find_spec", return_value=None),
                patch.dict(os.environ, {"PODLOCAL_CONFIG_PATH": str(cfg_path), "GEMINI_API_KEY": "test-key"}, clear=False),
            ):
                self.assertEqual(resolve_asr_backend("auto"), "cloud")


if __name__ == "__main__":
    unittest.main()
