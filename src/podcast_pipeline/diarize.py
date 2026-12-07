"""Local Apple Silicon speaker diarization (Senko CoreML CAM++ primary, MLX Sortformer fallback)."""

from __future__ import annotations

import argparse
import json
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from scipy.ndimage import median_filter

from .audio import format_timestamp, normalize_to_wav, probe_audio

DEFAULT_DIARIZATION_BACKEND = "senko"
DEFAULT_SENKO_MODEL_ID = "senko/pyannote-coreml-vad+cam++-embeddings"
DEFAULT_SORTFORMER_MODEL = "mlx-community/diar_streaming_sortformer_4spk-v2.1-fp16"
DEFAULT_DIARIZATION_MODEL = DEFAULT_SENKO_MODEL_ID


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

    Default backend is ``senko`` (CoreML Pyannote VAD + CAM++ global embeddings,
    unlimited speakers, ~3-8s for a 60-minute episode, zero long-form drift).
    Pass ``backend="sortformer"`` to use MLX Sortformer v2.1 (<=4 speakers).
    """
    if cache_path is not None and not force:
        cpath = Path(cache_path).expanduser().resolve()
        if cpath.exists():
            return DiarizationResult.load_json(cpath)

    src = Path(audio_path).expanduser().resolve()
    wav_path = src if src.suffix.lower() == ".wav" else normalize_to_wav(src)
    info = probe_audio(wav_path)

    chosen = backend.lower().strip()
    if chosen == "senko":
        try:
            result = _diarize_with_senko(
                wav_path,
                info.duration_seconds,
                num_speakers=num_speakers,
                merge_gap_seconds=merge_gap_seconds,
                verbose=verbose,
            )
        except ImportError:
            if verbose:
                print("[diarize] senko not installed; falling back to MLX Sortformer.")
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
        choices=["senko", "sortformer"],
        default=DEFAULT_DIARIZATION_BACKEND,
        help="Diarization backend (default: senko)",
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
