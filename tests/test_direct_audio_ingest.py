"""Tests for direct audio URL ingestion and downloaded-media validation (network mocked)."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from podcast_pipeline import ingest
from podcast_pipeline.ingest import (
    IngestionError,
    detect_platform,
    download_audio_resumable,
    is_direct_audio_url,
)


class _FakeResp:
    def __init__(self, body: bytes, ctype: str, status: int = 200) -> None:
        self._body = body
        self._pos = 0
        self.status = status
        self.headers = {"Content-Type": ctype}

    def read(self, n: int = -1) -> bytes:
        if n < 0:
            n = len(self._body)
        chunk = self._body[self._pos : self._pos + n]
        self._pos += len(chunk)
        return chunk

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class TestDirectAudioDetection(unittest.TestCase):
    def test_direct_mp3_url_detected(self):
        url = "https://podcasts.example.com/a/b/episode.mp3"
        self.assertTrue(is_direct_audio_url(url))
        self.assertTrue(is_direct_audio_url("https://cdn.example.com/x.M4A?token=abc&e=1"))
        self.assertFalse(is_direct_audio_url("https://example.com/episode/123"))
        with mock.patch.object(ingest, "expand_short_url", side_effect=lambda u: u):
            self.assertEqual(detect_platform(url), ("direct_audio", url))

    def test_content_type_audio_routes_to_direct_audio(self):
        url = "https://media.example.com/stream/12345"
        with mock.patch.object(ingest, "expand_short_url", side_effect=lambda u: u), mock.patch.object(
            ingest, "probe_remote_content_type", return_value="audio/mpeg"
        ), mock.patch.object(ingest, "ingest_direct_audio") as direct, mock.patch.object(
            ingest, "ingest_web_episode"
        ) as web:
            direct.return_value = (mock.sentinel.meta, "")
            result = ingest.ingest_episode(url, output_root=tempfile.gettempdir(), dry_run=True)
        self.assertIs(result, mock.sentinel.meta)
        direct.assert_called_once()
        web.assert_not_called()

    def test_probe_remote_content_type_parses_header(self):
        with mock.patch.object(ingest, "urlopen", return_value=_FakeResp(b"", "audio/mpeg; charset=binary")):
            self.assertEqual(ingest.probe_remote_content_type("https://x.example.com/s"), "audio/mpeg")


class TestDownloadValidation(unittest.TestCase):
    def test_html_challenge_response_rejected(self):
        html = b"<!DOCTYPE html><html><head><title>Just a moment...</title></head></html>"
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(
            ingest, "urlopen", return_value=_FakeResp(html, "text/html; charset=UTF-8")
        ) as op:
            dest = Path(tmp) / "audio.mp3"
            with self.assertRaises(IngestionError) as ctx:
                download_audio_resumable("https://cdn.example.com/ep.mp3", dest, retries=1)
            self.assertIn("challenge", str(ctx.exception))
            self.assertFalse(dest.exists())
            self.assertFalse(dest.with_suffix(".mp3.part").exists())
            ua = op.call_args[0][0].get_header("User-agent")
            self.assertTrue(ua.startswith("Mozilla/5.0"))

    def test_real_audio_accepted(self):
        body = b"ID3\x04\x00\x00\x00" + b"\x00" * 4096
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(
            ingest, "urlopen", return_value=_FakeResp(body, "audio/mpeg")
        ):
            dest = Path(tmp) / "audio.mp3"
            download_audio_resumable("https://cdn.example.com/ep.mp3", dest, retries=1)
            self.assertEqual(dest.read_bytes(), body)


if __name__ == "__main__":
    unittest.main()
