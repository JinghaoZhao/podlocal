"""Tests for cross-platform zero-token Sherpa-ONNX speaker diarization."""

from __future__ import annotations

import io
import os
import sys
import tarfile
import tempfile
import types
import unittest
from dataclasses import dataclass
from pathlib import Path
from unittest import mock

from podcast_pipeline import diarize as diarize_mod


@dataclass
class _FakeSegment:
    start: float
    end: float
    speaker: int


class _FakeResult:
    def __init__(self, segments: list[_FakeSegment]) -> None:
        self._segments = segments

    def sort_by_start_time(self) -> list[_FakeSegment]:
        return sorted(self._segments, key=lambda s: (s.start, s.end))


def _make_fake_sherpa_module(captured: dict) -> types.ModuleType:
    mod = types.ModuleType("sherpa_onnx")

    class _CfgObj:
        def __init__(self, **kwargs):
            for k, v in kwargs.items():
                setattr(self, k, v)

        def validate(self) -> bool:
            return True

    mod.OfflineSpeakerSegmentationPyannoteModelConfig = _CfgObj
    mod.OfflineSpeakerSegmentationModelConfig = _CfgObj
    mod.SpeakerEmbeddingExtractorConfig = _CfgObj
    mod.FastClusteringConfig = _CfgObj
    mod.OfflineSpeakerDiarizationConfig = _CfgObj

    class _FakeDiarizer:
        sample_rate = 16000

        def __init__(self, config):
            captured["config"] = config

        def process(self, samples):
            captured["samples_len"] = len(samples)
            return _FakeResult(
                [
                    _FakeSegment(start=18.0, end=30.0, speaker=1),
                    _FakeSegment(start=0.0, end=12.0, speaker=0),
                    _FakeSegment(start=12.5, end=17.5, speaker=0),
                ]
            )

    mod.OfflineSpeakerDiarization = _FakeDiarizer
    mod.read_wave = lambda path: ([0.0] * 16000, 16000)
    return mod


class SherpaOnnxDiarizationTests(unittest.TestCase):
    def test_ensure_sherpa_models_reuses_cached_weights_without_network(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            seg = root / diarize_mod.SHERPA_SEG_DIRNAME / "model.onnx"
            seg.parent.mkdir(parents=True, exist_ok=True)
            seg.write_bytes(b"fake-seg")
            emb = root / diarize_mod.SHERPA_EMB_FILENAME
            emb.write_bytes(b"fake-emb")

            with mock.patch.object(diarize_mod, "_download_file_atomic") as dl:
                got_seg, got_emb = diarize_mod._ensure_sherpa_models(cache_dir=root, verbose=False)
                dl.assert_not_called()
            self.assertEqual(got_seg.resolve(), seg.resolve())
            self.assertEqual(got_emb.resolve(), emb.resolve())

    def test_safe_extract_tar_bz2_blocks_path_traversal_and_symlinks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad_tar = root / "traversal.tar.bz2"
            with tarfile.open(bad_tar, "w:bz2") as tf:
                info = tarfile.TarInfo(name="../escape.txt")
                data = b"nope"
                info.size = len(data)
                tf.addfile(info, io.BytesIO(data))
            with self.assertRaises(ValueError):
                diarize_mod._safe_extract_tar_bz2(bad_tar, root / "out")

            sym_tar = root / "symlink.tar.bz2"
            with tarfile.open(sym_tar, "w:bz2") as tf:
                info = tarfile.TarInfo(name="link.onnx")
                info.type = tarfile.SYMTYPE
                info.linkname = "/etc/passwd"
                tf.addfile(info)
            with self.assertRaises(ValueError):
                diarize_mod._safe_extract_tar_bz2(sym_tar, root / "out2")

    def test_diarize_with_sherpa_onnx_merges_turns_and_honors_num_speakers(self) -> None:
        captured: dict = {}
        fake_mod = _make_fake_sherpa_module(captured)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            wav = root / "clip.wav"
            wav.write_bytes(b"RIFF")
            seg = root / diarize_mod.SHERPA_SEG_DIRNAME / "model.onnx"
            seg.parent.mkdir(parents=True, exist_ok=True)
            seg.write_bytes(b"seg")
            emb = root / diarize_mod.SHERPA_EMB_FILENAME
            emb.write_bytes(b"emb")

            with mock.patch.dict(sys.modules, {"sherpa_onnx": fake_mod}):
                res = diarize_mod._diarize_with_sherpa_onnx(
                    wav,
                    duration_seconds=30.0,
                    num_speakers=2,
                    min_speaker_total_seconds=1.0,
                    merge_gap_seconds=1.0,
                    cache_dir=root,
                    verbose=False,
                )

            self.assertEqual(res.model_id, diarize_mod.DEFAULT_SHERPA_MODEL_ID)
            self.assertEqual(res.num_speakers, 2)
            # First two SPEAKER_0 turns (0..12 and 12.5..17.5) merge cleanly (gap 0.5s <= 1.0s)
            self.assertEqual(len(res.turns), 2)
            self.assertEqual(res.turns[0].speaker, "Speaker 1")
            self.assertAlmostEqual(res.turns[0].start, 0.0, places=2)
            self.assertAlmostEqual(res.turns[0].end, 17.5, places=2)
            self.assertEqual(res.turns[1].speaker, "Speaker 2")
            self.assertEqual(captured["config"].clustering.num_clusters, 2)

    def test_diarize_audio_auto_falls_back_from_senko_and_sortformer_to_sherpa_onnx(self) -> None:
        fake_info = types.SimpleNamespace(duration_seconds=30.0, sample_rate=16000)
        fake_res = diarize_mod.DiarizationResult(
            model_id=diarize_mod.DEFAULT_SHERPA_MODEL_ID,
            duration_seconds=30.0,
            elapsed_seconds=0.4,
            num_speakers=2,
            turns=[],
            speaker_stats=[],
        )
        with tempfile.TemporaryDirectory() as tmp:
            wav = Path(tmp) / "test.wav"
            wav.write_bytes(b"RIFF")
            with (
                mock.patch.object(diarize_mod, "probe_audio", return_value=fake_info),
                mock.patch.object(diarize_mod, "_diarize_with_senko", side_effect=ImportError("no senko")),
                mock.patch.object(diarize_mod, "_diarize_with_sortformer", side_effect=ImportError("no mlx")),
                mock.patch.object(diarize_mod, "_diarize_with_sherpa_onnx", return_value=fake_res) as sherpa_fn,
            ):
                got = diarize_mod.diarize_audio(wav, backend="senko", verbose=False)
            self.assertEqual(got.model_id, diarize_mod.DEFAULT_SHERPA_MODEL_ID)
            sherpa_fn.assert_called_once()


if __name__ == "__main__":
    unittest.main()
