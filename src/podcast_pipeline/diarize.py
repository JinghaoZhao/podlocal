"""Local zero-token speaker diarization (Senko CoreML, MLX Sortformer, and cross-platform Sherpa-ONNX)."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import tarfile
import time
import urllib.request
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from scipy.ndimage import median_filter

from .audio import format_timestamp, normalize_to_wav, probe_audio

DEFAULT_DIARIZATION_BACKEND = "senko"
DEFAULT_SENKO_MODEL_ID = "senko/pyannote-coreml-vad+cam++-embeddings"
DEFAULT_SORTFORMER_MODEL = "mlx-community/diar_streaming_sortformer_4spk-v2.1-fp16"
DEFAULT_SHERPA_MODEL_ID = "sherpa-onnx/pyannote-seg-3.0+3dspeaker-eres2net"
DEFAULT_DIARIZATION_MODEL = DEFAULT_SENKO_MODEL_ID
SUPPORTED_DIARIZATION_BACKENDS = ("senko", "sortformer", "sherpa-onnx", "auto")

SHERPA_SEG_ARCHIVE_URL = (
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
    "speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2"
)
SHERPA_EMB_MODEL_URL = (
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
    "speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx"
)
SHERPA_SEG_DIRNAME = "sherpa-onnx-pyannote-segmentation-3-0"
SHERPA_EMB_FILENAME = "3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx"


@dataclass
class DiarizationTurn:
    """A single non-overlapping primary speaker turn."""

    start: float
    end: float
    speaker_id: int
    speaker: str

    @property
    def duration(self) -> float:
        return max(0.0, self.end - self.start)

    def to_dict(self) -> Dict[str, Any]:
        return {
            "start": round(self.start, 3),
            "end": round(self.end, 3),
            "time": format_timestamp(self.start),
            "duration": round(self.duration, 3),
            "speaker_id": self.speaker_id,
            "speaker": self.speaker,
        }


@dataclass
class SpeakerStat:
    """Summary statistics for a detected speaker."""

    speaker_id: int
    speaker: str
    total_seconds: float
    share_pct: float
    turn_count: int


@dataclass
class DiarizationResult:
    """Full diarization output for an audio recording."""

    model_id: str
    duration_seconds: float
    elapsed_seconds: float
    num_speakers: int
    turns: List[DiarizationTurn]
    speaker_stats: List[SpeakerStat]

    def to_dict(self) -> Dict[str, Any]:
        return {
            "schema_version": "1.0",
            "model_id": self.model_id,
            "duration_seconds": round(self.duration_seconds, 3),
            "elapsed_seconds": round(self.elapsed_seconds, 3),
            "num_speakers": self.num_speakers,
            "speaker_stats": [asdict(s) for s in self.speaker_stats],
            "turns": [t.to_dict() for t in self.turns],
        }

    def save_json(self, path: Path | str) -> Path:
        out = Path(path).expanduser().resolve()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(
            json.dumps(self.to_dict(), ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        return out

    @classmethod
    def load_json(cls, path: Path | str) -> "DiarizationResult":
        data = json.loads(Path(path).read_text(encoding="utf-8"))
        turns = [
            DiarizationTurn(
                start=float(t["start"]),
                end=float(t["end"]),
                speaker_id=int(t["speaker_id"]),
                speaker=str(t["speaker"]),
            )
            for t in data["turns"]
        ]
        stats = [
            SpeakerStat(
                speaker_id=int(s["speaker_id"]),
                speaker=str(s["speaker"]),
                total_seconds=float(s["total_seconds"]),
                share_pct=float(s["share_pct"]),
                turn_count=int(s["turn_count"]),
            )
            for s in data.get("speaker_stats", [])
        ]
        return cls(
            model_id=str(data["model_id"]),
            duration_seconds=float(data["duration_seconds"]),
            elapsed_seconds=float(data.get("elapsed_seconds", 0.0)),
            num_speakers=int(data["num_speakers"]),
            turns=turns,
            speaker_stats=stats,
        )


def _finalize_turns_and_stats(
    raw_turns: List[Tuple[float, float, Any]],
    total_duration: float,
    *,
    merge_gap_seconds: float = 1.0,
    min_turn_seconds: float = 0.25,
) -> Tuple[List[DiarizationTurn], List[SpeakerStat]]:
    """Sort, merge adjacent same-speaker turns, relabel by first appearance, and compute stats."""
    ordered = sorted(raw_turns, key=lambda x: (x[0], x[1]))
    merged: List[Tuple[float, float, Any]] = []
    for start_s, end_s, raw_spk in ordered:
        start_s = max(0.0, min(total_duration, float(start_s)))
        end_s = max(start_s, min(total_duration, float(end_s)))
        if end_s - start_s < min_turn_seconds:
            continue
        if (
            merged
            and merged[-1][2] == raw_spk
            and (start_s - merged[-1][1]) <= merge_gap_seconds
        ):
            merged[-1] = (merged[-1][0], max(merged[-1][1], end_s), raw_spk)
        else:
            merged.append((start_s, end_s, raw_spk))

    if not merged:
        return [], []

    spk_to_id: Dict[Any, int] = {}
    turns: List[DiarizationTurn] = []
    for start_s, end_s, raw_spk in merged:
        if raw_spk not in spk_to_id:
            spk_to_id[raw_spk] = len(spk_to_id) + 1
        spk_id = spk_to_id[raw_spk]
        turns.append(
            DiarizationTurn(
                start=start_s,
                end=end_s,
                speaker_id=spk_id,
                speaker=f"Speaker {spk_id}",
            )
        )

    totals: Dict[int, float] = {}
    counts: Dict[int, int] = {}
    for t in turns:
        totals[t.speaker_id] = totals.get(t.speaker_id, 0.0) + t.duration
        counts[t.speaker_id] = counts.get(t.speaker_id, 0) + 1
    all_speech = sum(totals.values()) or 1.0
    stats = [
        SpeakerStat(
            speaker_id=spk_id,
            speaker=f"Speaker {spk_id}",
            total_seconds=round(totals[spk_id], 2),
            share_pct=round(100.0 * totals[spk_id] / all_speech, 1),
            turn_count=counts[spk_id],
        )
        for spk_id in sorted(totals.keys())
    ]
    return turns, stats


def _merge_senko_clusters_by_centroid(
    segments: List[Dict[str, Any]],
    centroids: Dict[str, Any],
    *,
    num_speakers: Optional[int] = None,
    auto_merge_cosine: float = 0.78,
) -> Dict[str, str]:
    """Agglomeratively merge over-split Senko speaker clusters via CAM++ centroid cosine similarity.

    Common in podcasts where the host records an intro/outro with BGM or a
    different mic EQ from the main interview: Senko puts them in distinct
    sub-clusters whose CAM++ voiceprints still have ~0.79-0.85 cosine
    similarity (vs ~0.45-0.65 between different speakers).
    """
    durations: Dict[str, float] = {}
    for seg in segments:
        spk = str(seg["speaker"])
        durations[spk] = durations.get(spk, 0.0) + max(
            0.0, float(seg["end"]) - float(seg["start"])
        )

    active = [spk for spk in durations if spk in centroids]
    if len(active) <= 1:
        return {spk: spk for spk in durations}

    # Each cluster maps canonical_key -> (unit_centroid, weight_seconds, member_labels)
    clusters: Dict[str, Tuple[np.ndarray, float, List[str]]] = {}
    for spk in active:
        vec = np.asarray(centroids[spk], dtype=np.float32)
        norm = float(np.linalg.norm(vec))
        if norm > 0:
            vec = vec / norm
        clusters[spk] = (vec, max(1.0, durations[spk]), [spk])

    def best_pair() -> Tuple[float, str, str]:
        keys = sorted(clusters.keys())
        best_sim = -1.0
        pair = (keys[0], keys[1])
        for i in range(len(keys)):
            vi = clusters[keys[i]][0]
            for j in range(i + 1, len(keys)):
                sim = float(np.dot(vi, clusters[keys[j]][0]))
                if sim > best_sim:
                    best_sim = sim
                    pair = (keys[i], keys[j])
        return best_sim, pair[0], pair[1]

    while len(clusters) > 1:
        sim, a, b = best_pair()
        must_merge = num_speakers is not None and len(clusters) > num_speakers
        should_auto_merge = num_speakers is None and sim >= auto_merge_cosine
        if not (must_merge or should_auto_merge):
            break
        va, wa, ma = clusters[a]
        vb, wb, mb = clusters[b]
        # Keep the label of the larger-duration cluster as canonical
        keep, drop = (a, b) if wa >= wb else (b, a)
        combined = va * wa + vb * wb
        cnorm = float(np.linalg.norm(combined))
        if cnorm > 0:
            combined = combined / cnorm
        clusters[keep] = (combined, wa + wb, ma + mb)
        del clusters[drop]

    mapping: Dict[str, str] = {spk: spk for spk in durations}
    for canon, (_, _, members) in clusters.items():
        for m in members:
            mapping[m] = canon
    return mapping


def _diarize_with_senko(
    wav_path: Path,
    duration_seconds: float,
    *,
    num_speakers: Optional[int] = None,
    merge_gap_seconds: float = 1.0,
    auto_merge_cosine: float = 0.78,
    verbose: bool = True,
) -> DiarizationResult:
    """Run Senko CoreML Pyannote VAD + CAM++ global embeddings diarization."""
    import senko

    t0 = time.perf_counter()
    if verbose:
        print(
            f"[diarize] Running Senko CoreML VAD + CAM++ on {wav_path.name} "
            f"({duration_seconds:.1f}s, num_speakers={num_speakers}) ..."
        )
    diarizer = senko.Diarizer(device="auto", warmup=False, quiet=True)
    res = diarizer.diarize(str(wav_path), generate_colors=False)

    segments = res.get("merged_segments") or []
    centroids = res.get("speaker_centroids") or {}
    cluster_map = _merge_senko_clusters_by_centroid(
        segments,
        centroids,
        num_speakers=num_speakers,
        auto_merge_cosine=auto_merge_cosine,
    )

    raw_turns: List[Tuple[float, float, str]] = [
        (float(s["start"]), float(s["end"]), cluster_map.get(str(s["speaker"]), str(s["speaker"])))
        for s in segments
    ]
    turns, stats = _finalize_turns_and_stats(
        raw_turns,
        total_duration=duration_seconds,
        merge_gap_seconds=merge_gap_seconds,
    )
    elapsed = time.perf_counter() - t0
    return DiarizationResult(
        model_id=DEFAULT_SENKO_MODEL_ID,
        duration_seconds=duration_seconds,
        elapsed_seconds=elapsed,
        num_speakers=len(stats),
        turns=turns,
        speaker_stats=stats,
    )


def _probs_to_exclusive_turns(
    probs: np.ndarray,
    frame_duration: float,
    total_duration: float,
    *,
    threshold: float = 0.5,
    num_speakers: Optional[int] = None,
    min_speaker_total_seconds: float = 5.0,
    median_window_frames: int = 5,
    bridge_gap_seconds: float = 0.45,
    min_turn_seconds: float = 0.35,
    merge_gap_seconds: float = 1.0,
) -> Tuple[List[DiarizationTurn], List[SpeakerStat]]:
    """Convert Sortformer frame probabilities (T, K) into exclusive turns without dropping speech."""
    if probs.size == 0:
        return [], []

    n_frames, n_slots = probs.shape
    smoothed = (
        median_filter(probs, size=(median_window_frames, 1))
        if median_window_frames > 1 and n_frames >= median_window_frames
        else probs.copy()
    )

    # Identify all genuine speech frames first so pruning never drops real speech
    speech_mask = smoothed.max(axis=1) >= threshold
    active_mass = np.where(smoothed >= threshold, smoothed, 0.0).sum(axis=0)
    active_seconds = (smoothed >= threshold).sum(axis=0) * frame_duration

    if num_speakers is not None and 0 < num_speakers < n_slots:
        ranked = np.argsort(-active_mass)
        keep_slots = [int(i) for i in ranked[:num_speakers] if active_mass[i] > 0]
    else:
        keep_slots = [
            int(i)
            for i in range(n_slots)
            if active_seconds[i] >= min_speaker_total_seconds
        ]
        if not keep_slots and active_mass.max() > 0:
            keep_slots = [int(np.argmax(active_mass))]

    if not keep_slots:
        return [], []

    # Assign every speech frame to the highest-probability kept slot (zero speech dropped)
    kept_probs = smoothed[:, keep_slots]
    best_kept_idx = kept_probs.argmax(axis=1)
    best_slots = np.array([keep_slots[i] for i in best_kept_idx], dtype=np.int32)
    frame_labels = np.where(speech_mask, best_slots, -1)

    # Run-length encode
    runs: List[List[int]] = []
    cur_label = int(frame_labels[0])
    cur_start = 0
    for idx in range(1, n_frames):
        lbl = int(frame_labels[idx])
        if lbl != cur_label:
            runs.append([cur_start, idx, cur_label])
            cur_start = idx
            cur_label = lbl
    runs.append([cur_start, n_frames, cur_label])

    # Bridge short silence dips inside the same speaker
    bridge_frames = max(1, int(round(bridge_gap_seconds / frame_duration)))
    changed = True
    while changed:
        changed = False
        merged: List[List[int]] = []
        i = 0
        while i < len(runs):
            if (
                i > 0
                and i + 1 < len(runs)
                and runs[i][2] == -1
                and (runs[i][1] - runs[i][0]) <= bridge_frames
                and merged
                and merged[-1][2] == runs[i + 1][2]
                and merged[-1][2] != -1
            ):
                merged[-1][1] = runs[i + 1][1]
                i += 2
                changed = True
            else:
                merged.append(runs[i])
                i += 1
        runs = merged

    # Absorb ultra-short blips
    min_turn_frames = max(1, int(round(min_turn_seconds / frame_duration)))
    cleaned: List[List[int]] = []
    for i, run in enumerate(runs):
        start_f, end_f, slot = run
        if slot != -1 and (end_f - start_f) < min_turn_frames:
            prev_slot = cleaned[-1][2] if cleaned else -1
            next_slot = runs[i + 1][2] if i + 1 < len(runs) else -1
            if prev_slot != -1 and prev_slot == next_slot:
                cleaned[-1][1] = end_f
                continue
            slot = -1
        if cleaned and cleaned[-1][2] == slot:
            cleaned[-1][1] = end_f
        else:
            cleaned.append([start_f, end_f, slot])

    raw_turns = [
        (start_f * frame_duration, end_f * frame_duration, slot)
        for start_f, end_f, slot in cleaned
        if slot != -1
    ]
    return _finalize_turns_and_stats(
        raw_turns,
        total_duration=total_duration,
        merge_gap_seconds=merge_gap_seconds,
        min_turn_seconds=min_turn_seconds,
    )


def _diarize_with_sortformer(
    wav_path: Path,
    duration_seconds: float,
    *,
    model_id: str = DEFAULT_SORTFORMER_MODEL,
    num_speakers: Optional[int] = None,
    chunk_duration: float = 10.0,
    threshold: float = 0.5,
    min_speaker_total_seconds: float = 5.0,
    merge_gap_seconds: float = 1.0,
    verbose: bool = True,
) -> DiarizationResult:
    """Run MLX streaming Sortformer v2.1 diarization (<=4 speakers)."""
    import mlx.core as mx
    from mlx_audio.vad import load as load_vad

    t0 = time.perf_counter()
    if verbose:
        print(f"[diarize] Loading {model_id} ...")
    model = load_vad(model_id)

    proc = model._processor_config
    subsampling_factor = model.config.fc_encoder_config.subsampling_factor
    frame_duration = (proc.hop_length * subsampling_factor) / proc.sampling_rate

    prob_chunks: List[np.ndarray] = []
    for chunk_out in model.generate_stream(
        str(wav_path),
        sample_rate=16000,
        chunk_duration=chunk_duration,
        threshold=threshold,
        verbose=False,
    ):
        if chunk_out.speaker_probs is not None:
            prob_chunks.append(np.asarray(chunk_out.speaker_probs, dtype=np.float32))

    all_probs = (
        np.concatenate(prob_chunks, axis=0)
        if prob_chunks
        else np.zeros((0, model.config.modules_config.num_speakers), dtype=np.float32)
    )
    turns, stats = _probs_to_exclusive_turns(
        all_probs,
        frame_duration=frame_duration,
        total_duration=duration_seconds,
        threshold=threshold,
        num_speakers=num_speakers,
        min_speaker_total_seconds=min_speaker_total_seconds,
        merge_gap_seconds=merge_gap_seconds,
    )
    mx.clear_cache()
    elapsed = time.perf_counter() - t0
    return DiarizationResult(
        model_id=model_id,
        duration_seconds=duration_seconds,
        elapsed_seconds=elapsed,
        num_speakers=len(stats),
        turns=turns,
        speaker_stats=stats,
    )


def _sherpa_cache_dir(cache_dir: Optional[Path | str] = None) -> Path:
    """Return local cache directory for zero-token Sherpa-ONNX diarization weights."""
    if cache_dir is not None:
        return Path(cache_dir).expanduser().resolve()
    env_cache = os.environ.get("PODLOCAL_CACHE_DIR")
    if env_cache:
        return Path(env_cache).expanduser().resolve() / "sherpa-onnx"
    xdg = os.environ.get("XDG_CACHE_HOME")
    base = Path(xdg).expanduser().resolve() if xdg else Path.home() / ".cache"
    return base / "podlocal" / "sherpa-onnx"


def _download_file_atomic(url: str, dest: Path, *, verbose: bool = True) -> Path:
    """Download a file atomically via a sibling temporary path."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(f".{dest.name}.part.{os.getpid()}")
    if verbose:
        print(f"[diarize] Downloading {dest.name} (zero HF_TOKEN required) ...")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "PodLocal/0.5.0"})
        with urllib.request.urlopen(req, timeout=120) as resp, tmp.open("wb") as out:
            shutil.copyfileobj(resp, out)
        tmp.replace(dest)
    except Exception:
        if tmp.exists():
            tmp.unlink(missing_ok=True)
        raise
    return dest


def _safe_extract_tar_bz2(archive_path: Path, dest_dir: Path) -> None:
    """Extract a .tar.bz2 archive while blocking path-traversal and link attacks."""
    dest_root = dest_dir.resolve()
    with tarfile.open(archive_path, "r:bz2") as tf:
        members = tf.getmembers()
        for member in members:
            if member.issym() or member.islnk():
                raise ValueError(f"Refusing unsafe link member in archive: {member.name}")
            member_path = (dest_root / member.name).resolve()
            if member_path != dest_root and dest_root not in member_path.parents:
                raise ValueError(f"Refusing unsafe path traversal in archive: {member.name}")
        tf.extractall(path=dest_root, members=members)


def _ensure_sherpa_models(
    cache_dir: Optional[Path | str] = None,
    *,
    verbose: bool = True,
) -> Tuple[Path, Path]:
    """Ensure Pyannote 3.0 ONNX segmentation + 3D-Speaker embedding models exist locally."""
    root = _sherpa_cache_dir(cache_dir)
    root.mkdir(parents=True, exist_ok=True)

    seg_dir = root / SHERPA_SEG_DIRNAME
    seg_model = seg_dir / "model.onnx"
    seg_int8 = seg_dir / "model.int8.onnx"
    if not seg_model.is_file() and not seg_int8.is_file():
        archive = root / f"{SHERPA_SEG_DIRNAME}.tar.bz2"
        _download_file_atomic(SHERPA_SEG_ARCHIVE_URL, archive, verbose=verbose)
        try:
            _safe_extract_tar_bz2(archive, root)
        finally:
            archive.unlink(missing_ok=True)
    chosen_seg = seg_model if seg_model.is_file() else seg_int8
    if not chosen_seg.is_file():
        raise FileNotFoundError(
            f"Sherpa-ONNX segmentation model missing after extraction in {seg_dir}"
        )

    emb_model = root / SHERPA_EMB_FILENAME
    if not emb_model.is_file():
        _download_file_atomic(SHERPA_EMB_MODEL_URL, emb_model, verbose=verbose)

    return chosen_seg, emb_model


def _diarize_with_sherpa_onnx(
    wav_path: Path,
    duration_seconds: float,
    *,
    num_speakers: Optional[int] = None,
    threshold: float = 0.5,
    min_speaker_total_seconds: float = 5.0,
    merge_gap_seconds: float = 1.0,
    cache_dir: Optional[Path | str] = None,
    verbose: bool = True,
) -> DiarizationResult:
    """Run cross-platform zero-token speaker diarization via Sherpa-ONNX (Linux/Windows/macOS CPU & CUDA)."""
    import sherpa_onnx

    t0 = time.perf_counter()
    seg_model, emb_model = _ensure_sherpa_models(cache_dir=cache_dir, verbose=verbose)

    try:
        num_threads = max(1, int(os.environ.get("PODLOCAL_SHERPA_NUM_THREADS") or (os.cpu_count() or 2)))
    except ValueError:
        num_threads = 2
    num_threads = min(num_threads, 8)

    if verbose:
        print(
            f"[diarize] Running Sherpa-ONNX Pyannote 3.0 + 3D-Speaker on {wav_path.name} "
            f"({duration_seconds:.1f}s, threads={num_threads}) ..."
        )

    cluster_cfg = (
        sherpa_onnx.FastClusteringConfig(num_clusters=int(num_speakers))
        if num_speakers is not None and num_speakers > 0
        else sherpa_onnx.FastClusteringConfig(
            num_clusters=-1,
            cluster_threshold=float(threshold),
        )
    )
    config = sherpa_onnx.OfflineSpeakerDiarizationConfig(
        segmentation=sherpa_onnx.OfflineSpeakerSegmentationModelConfig(
            pyannote=sherpa_onnx.OfflineSpeakerSegmentationPyannoteModelConfig(
                model=str(seg_model)
            ),
            num_threads=num_threads,
        ),
        embedding=sherpa_onnx.SpeakerEmbeddingExtractorConfig(
            model=str(emb_model),
            num_threads=num_threads,
        ),
        clustering=cluster_cfg,
        min_duration_on=0.3,
        min_duration_off=0.5,
    )
    if hasattr(config, "validate") and not config.validate():
        raise RuntimeError("Invalid Sherpa-ONNX OfflineSpeakerDiarizationConfig")

    diarizer = sherpa_onnx.OfflineSpeakerDiarization(config)
    if hasattr(sherpa_onnx, "read_wave"):
        samples, sample_rate = sherpa_onnx.read_wave(str(wav_path))
    else:
        import soundfile as sf

        data, sample_rate = sf.read(str(wav_path), dtype="float32", always_2d=False)
        if getattr(data, "ndim", 1) > 1:
            data = data.mean(axis=1)
        samples = data.tolist() if hasattr(data, "tolist") else data

    if hasattr(diarizer, "sample_rate") and sample_rate != diarizer.sample_rate:
        raise ValueError(
            f"Expected {diarizer.sample_rate}Hz mono WAV for Sherpa-ONNX, got {sample_rate}Hz"
        )

    raw_result = diarizer.process(samples)
    ordered = raw_result.sort_by_start_time() if hasattr(raw_result, "sort_by_start_time") else raw_result

    raw_turns: List[Tuple[float, float, str]] = []
    for seg in ordered:
        start = float(getattr(seg, "start", 0.0))
        end = float(getattr(seg, "end", start))
        spk = getattr(seg, "speaker", 0)
        if end > start:
            raw_turns.append((start, end, f"SPEAKER_{spk}"))

    turns, stats = _finalize_turns_and_stats(
        raw_turns,
        duration_seconds,
        merge_gap_seconds=merge_gap_seconds,
    )
    elapsed = round(time.perf_counter() - t0, 2)
    return DiarizationResult(
        model_id=DEFAULT_SHERPA_MODEL_ID,
        duration_seconds=round(duration_seconds, 2),
        elapsed_seconds=elapsed,
        num_speakers=len(stats),
        turns=turns,
        speaker_stats=stats,
    )


def diarize_audio(
    audio_path: Path | str,
    *,
    backend: str = DEFAULT_DIARIZATION_BACKEND,
    model_id: Optional[str] = None,
    num_speakers: Optional[int] = None,
    chunk_duration: float = 10.0,
    threshold: float = 0.5,
    min_speaker_total_seconds: float = 5.0,
    merge_gap_seconds: float = 1.0,
    cache_path: Optional[Path | str] = None,
    force: bool = False,
    verbose: bool = True,
) -> DiarizationResult:
    """Run local speaker diarization on an audio file (zero HF token required).

    Default backend is ``senko`` (CoreML Pyannote VAD + CAM++ global embeddings on
    Apple Silicon), with automatic fallback to MLX ``sortformer`` (<=4 speakers) and
    cross-platform ``sherpa-onnx`` (Linux/Windows/Docker CPU & CUDA, zero HF_TOKEN).
    """
    if cache_path is not None and not force:
        cpath = Path(cache_path).expanduser().resolve()
        if cpath.exists():
            return DiarizationResult.load_json(cpath)

    src = Path(audio_path).expanduser().resolve()
    wav_path = src if src.suffix.lower() == ".wav" else normalize_to_wav(src)
    info = probe_audio(wav_path)

    chosen = backend.lower().strip()
    if chosen in ("senko", "auto"):
        try:
            result = _diarize_with_senko(
                wav_path,
                info.duration_seconds,
                num_speakers=num_speakers,
                merge_gap_seconds=merge_gap_seconds,
                verbose=verbose,
            )
        except ImportError:
            try:
                if verbose:
                    print("[diarize] senko not installed; trying MLX Sortformer ...")
                result = _diarize_with_sortformer(
                    wav_path,
                    info.duration_seconds,
                    model_id=model_id or DEFAULT_SORTFORMER_MODEL,
                    num_speakers=num_speakers,
                    chunk_duration=chunk_duration,
                    threshold=threshold,
                    min_speaker_total_seconds=min_speaker_total_seconds,
                    merge_gap_seconds=merge_gap_seconds,
                    verbose=verbose,
                )
            except ImportError:
                if verbose:
                    print("[diarize] MLX Sortformer not installed; trying cross-platform Sherpa-ONNX ...")
                result = _diarize_with_sherpa_onnx(
                    wav_path,
                    info.duration_seconds,
                    num_speakers=num_speakers,
                    threshold=threshold,
                    min_speaker_total_seconds=min_speaker_total_seconds,
                    merge_gap_seconds=merge_gap_seconds,
                    verbose=verbose,
                )
    elif chosen == "sortformer":
        result = _diarize_with_sortformer(
            wav_path,
            info.duration_seconds,
            model_id=model_id or DEFAULT_SORTFORMER_MODEL,
            num_speakers=num_speakers,
            chunk_duration=chunk_duration,
            threshold=threshold,
            min_speaker_total_seconds=min_speaker_total_seconds,
            merge_gap_seconds=merge_gap_seconds,
            verbose=verbose,
        )
    elif chosen == "sherpa-onnx":
        result = _diarize_with_sherpa_onnx(
            wav_path,
            info.duration_seconds,
            num_speakers=num_speakers,
            threshold=threshold,
            min_speaker_total_seconds=min_speaker_total_seconds,
            merge_gap_seconds=merge_gap_seconds,
            verbose=verbose,
        )
    else:
        raise ValueError(f"Unsupported diarization backend: {backend}")

    if verbose:
        summary = ", ".join(
            f"{s.speaker}: {s.total_seconds:.0f}s ({s.share_pct:.1f}%, {s.turn_count} turns)"
            for s in result.speaker_stats
        )
        print(
            f"[diarize] Done in {result.elapsed_seconds:.1f}s -> {len(result.turns)} turns, "
            f"{result.num_speakers} speakers ({summary})"
        )

    if cache_path is not None:
        result.save_json(cache_path)

    return result


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Run local Apple Silicon speaker diarization on an audio file."
    )
    parser.add_argument("audio", help="Path to audio file (.mp3/.m4a/.wav)")
    parser.add_argument(
        "-o", "--output", help="Output JSON path (default: <dir>/diarization.json)"
    )
    parser.add_argument(
        "--backend",
        choices=list(SUPPORTED_DIARIZATION_BACKENDS),
        default=DEFAULT_DIARIZATION_BACKEND,
        help="Diarization backend: senko, sortformer, sherpa-onnx, or auto (default: senko)",
    )
    parser.add_argument("--model", default=None, help="Optional Sortformer repo ID")
    parser.add_argument(
        "--num-speakers", type=int, default=None, help="Optional speaker count hint"
    )
    parser.add_argument(
        "--force", action="store_true", help="Ignore existing cache and re-run"
    )
    args = parser.parse_args()

    audio_path = Path(args.audio).expanduser().resolve()
    out_path = (
        Path(args.output).expanduser().resolve()
        if args.output
        else audio_path.parent / "diarization.json"
    )
    diarize_audio(
        audio_path,
        backend=args.backend,
        model_id=args.model,
        num_speakers=args.num_speakers,
        cache_path=out_path,
        force=args.force,
        verbose=True,
    )


if __name__ == "__main__":
    main()
