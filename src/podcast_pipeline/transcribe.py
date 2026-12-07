"""Diarize-first turn-aware local ASR pipeline (MLX Qwen3-ASR on Apple Silicon, faster-whisper cross-platform)."""

from __future__ import annotations

import argparse
import importlib.util
import json
import re
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

import numpy as np

from .audio import format_timestamp, load_wav_mono_float32, normalize_to_wav, probe_audio
from .diarize import (
    DEFAULT_DIARIZATION_BACKEND,
    DEFAULT_DIARIZATION_MODEL,
    DiarizationResult,
    DiarizationTurn,
    diarize_audio,
)

DEFAULT_ASR_MODEL = "mlx-community/Qwen3-ASR-1.7B-8bit"
DEFAULT_WHISPER_MODEL = "small"
DEFAULT_ASR_BACKEND = "auto"

_WHISPER_LANGUAGE_CODES: Dict[str, str] = {
    "chinese": "zh",
    "mandarin": "zh",
    "zh": "zh",
    "zh-cn": "zh",
    "zh-tw": "zh",
    "english": "en",
    "en": "en",
    "en-us": "en",
    "en-gb": "en",
    "japanese": "ja",
    "ja": "ja",
    "korean": "ko",
    "ko": "ko",
    "french": "fr",
    "fr": "fr",
    "german": "de",
    "de": "de",
    "spanish": "es",
    "es": "es",
}


def resolve_asr_backend(asr_backend: str = DEFAULT_ASR_BACKEND) -> str:
    """Resolve `auto|mlx|faster-whisper` into the concrete ASR backend name."""
    choice = (asr_backend or DEFAULT_ASR_BACKEND).strip().lower()
    if choice not in ("auto", "mlx", "faster-whisper"):
        raise ValueError(
            f"Unsupported --asr-backend {asr_backend!r}. Choose from: auto, mlx, faster-whisper."
        )
    if choice == "mlx":
        return "mlx"
    if choice == "faster-whisper":
        return "faster-whisper"

    if importlib.util.find_spec("mlx") is not None and importlib.util.find_spec("mlx_audio") is not None:
        return "mlx"
    if importlib.util.find_spec("faster_whisper") is not None:
        return "faster-whisper"
    raise RuntimeError(
        "No local ASR backend is installed.\n"
        "  - On Apple Silicon macOS: install `mlx-audio` (`uv sync` or `pip install -e .`)\n"
        "  - On Linux / Windows / Intel Mac / Docker: install `faster-whisper` (`pip install 'podlocal[whisper]'`)"
    )


def _clear_mlx_cache() -> None:
    try:
        import mlx.core as mx

        mx.clear_cache()
    except ImportError:
        pass


def _normalize_whisper_language(language: Optional[str]) -> Optional[str]:
    if not language:
        return None
    key = language.strip().lower()
    if key in _WHISPER_LANGUAGE_CODES:
        return _WHISPER_LANGUAGE_CODES[key]
    if len(key) == 2 and key.isalpha():
        return key
    return None


def _assign_speaker_by_overlap(
    start: float,
    end: float,
    diar_turns: Sequence[DiarizationTurn],
    speaker_map: Optional[Dict[str, str]] = None,
) -> str:
    if not diar_turns:
        return (speaker_map or {}).get("Speaker 1", "Speaker 1")
    overlaps: Dict[str, float] = {}
    for dt in diar_turns:
        ov = min(end, dt.end) - max(start, dt.start)
        if ov > 0:
            overlaps[dt.speaker] = overlaps.get(dt.speaker, 0.0) + ov
    if overlaps:
        raw_spk = max(overlaps.items(), key=lambda kv: kv[1])[0]
    else:
        mid = 0.5 * (start + end)
        nearest = min(diar_turns, key=lambda dt: abs(0.5 * (dt.start + dt.end) - mid))
        raw_spk = nearest.speaker
    return (speaker_map or {}).get(raw_spk, raw_spk)


def _transcribe_with_faster_whisper(
    wav_path: Path,
    *,
    model_name: str,
    language: Optional[str],
    diar_turns: Sequence[DiarizationTurn],
    speaker_map: Optional[Dict[str, str]] = None,
    verbose: bool = True,
) -> Tuple[List["TranscriptTurn"], str]:
    """Run cross-platform CPU/CUDA transcription using `faster-whisper`."""
    try:
        from faster_whisper import WhisperModel
    except ImportError as exc:
        raise RuntimeError(
            "faster-whisper is not installed. Install with: `pip install 'podlocal[whisper]'`"
        ) from exc

    device = "cpu"
    compute_type = "int8"
    try:
        import ctranslate2

        if ctranslate2.get_cuda_device_count() > 0:
            device = "cuda"
            compute_type = "float16"
    except Exception:
        pass

    eff_model = model_name
    if not eff_model or eff_model == DEFAULT_ASR_MODEL or eff_model.startswith("mlx-community/"):
        eff_model = DEFAULT_WHISPER_MODEL

    if verbose:
        print(
            f"[asr] Loading faster-whisper model={eff_model!r} "
            f"(device={device}, compute_type={compute_type}) ..."
        )

    model = WhisperModel(eff_model, device=device, compute_type=compute_type)
    lang_code = _normalize_whisper_language(language)
    segments, info = model.transcribe(
        str(wav_path),
        language=lang_code,
        vad_filter=True,
    )
    detected_lang = getattr(info, "language", None) or lang_code or "unknown"

    turns: List[TranscriptTurn] = []
    for seg in segments:
        txt = _clean_text(getattr(seg, "text", "") or "")
        if not _is_meaningful_text(txt):
            continue
        seg_start = round(float(getattr(seg, "start", 0.0)), 3)
        seg_end = round(float(getattr(seg, "end", seg_start)), 3)
        spk = _assign_speaker_by_overlap(seg_start, seg_end, diar_turns, speaker_map=speaker_map)
        turns.append(
            TranscriptTurn(
                index=len(turns) + 1,
                start=seg_start,
                end=seg_end,
                time=format_timestamp(seg_start),
                speaker=spk,
                text=txt,
                language=str(detected_lang),
            )
        )

    return turns, f"faster-whisper/{eff_model}"


@dataclass
class ASRSegmentPlan:
    """A prepared speaker-attributed audio slice ready for ASR."""

    turn_index: int
    start: float
    end: float
    pad_start: float
    pad_end: float
    speaker_id: int
    speaker: str


@dataclass
class TranscriptTurn:
    """A single timestamped, speaker-attributed transcript turn."""

    index: int
    start: float
    end: float
    time: str
    speaker: str
    text: str
    language: str

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


def _find_low_energy_split(
    waveform: np.ndarray,
    sr: int,
    search_start_s: float,
    search_end_s: float,
    window_ms: int = 200,
) -> float:
    """Find the lowest-RMS-energy timestamp inside [search_start_s, search_end_s]."""
    i0 = max(0, int(round(search_start_s * sr)))
    i1 = min(len(waveform), int(round(search_end_s * sr)))
    win = max(1, int(round(sr * window_ms / 1000.0)))
    if i1 - i0 <= win:
        return 0.5 * (search_start_s + search_end_s)

    seg = waveform[i0:i1]
    sq = seg.astype(np.float64) ** 2
    csum = np.concatenate(([0.0], np.cumsum(sq)))
    # Step by 40ms for speed
    step = max(1, int(round(sr * 0.04)))
    starts = np.arange(0, len(seg) - win, step)
    energies = (csum[starts + win] - csum[starts]) / win
    best_idx = int(starts[int(np.argmin(energies))])
    return (i0 + best_idx + win // 2) / sr


def _build_asr_plan(
    turns: Sequence[DiarizationTurn],
    waveform: np.ndarray,
    sr: int,
    duration_seconds: float,
    *,
    max_chunk_duration: float = 28.0,
    min_split_offset: float = 16.0,
    pad_seconds: float = 0.15,
    gap_fill_min_seconds: float = 2.5,
    gap_fill_rms_threshold: float = 0.025,
) -> List[ASRSegmentPlan]:
    """Prepare speaker-aware ASR chunks with low-energy splitting for long monologues."""
    # Optional safety net: if there are long un-diarized gaps with strong speech energy,
    # keep them only when they clearly exceed music/silence floor; Sortformer usually
    # covers speech well, so we attach any rare missed speech to the nearest speaker.
    base_turns: List[DiarizationTurn] = list(turns)
    if not base_turns:
        # Fallback: chunk whole recording into 25s slices under Speaker 1
        cur = 0.0
        while cur < duration_seconds:
            nxt = min(duration_seconds, cur + 25.0)
            base_turns.append(
                DiarizationTurn(start=cur, end=nxt, speaker_id=1, speaker="Speaker 1")
            )
            cur = nxt
    else:
        augmented: List[DiarizationTurn] = []
        prev_end = 0.0
        for idx, t in enumerate(base_turns):
            if t.start - prev_end >= gap_fill_min_seconds:
                s0 = int(round(prev_end * sr))
                s1 = int(round(t.start * sr))
                rms = float(np.sqrt(np.mean(waveform[s0:s1] ** 2))) if s1 > s0 else 0.0
                if rms >= gap_fill_rms_threshold:
                    # Only include if speech-like (avoid purely constant intro/outro BGM by
                    # checking if this gap is interior or has dynamic modulation)
                    if idx > 0:
                        augmented.append(
                            DiarizationTurn(
                                start=prev_end,
                                end=t.start,
                                speaker_id=t.speaker_id,
                                speaker=t.speaker,
                            )
                        )
            augmented.append(t)
            prev_end = max(prev_end, t.end)
        base_turns = augmented

    # Split long single-speaker turns at low-energy pause points
    split_turns: List[DiarizationTurn] = []
    for t in base_turns:
        if t.duration <= max_chunk_duration:
            split_turns.append(t)
            continue
        cursor = t.start
        while t.end - cursor > max_chunk_duration:
            search_lo = cursor + min_split_offset
            search_hi = cursor + max_chunk_duration
            split_pt = _find_low_energy_split(waveform, sr, search_lo, search_hi)
            split_turns.append(
                DiarizationTurn(
                    start=cursor,
                    end=split_pt,
                    speaker_id=t.speaker_id,
                    speaker=t.speaker,
                )
            )
            cursor = split_pt
        if t.end - cursor >= 0.25:
            split_turns.append(
                DiarizationTurn(
                    start=cursor,
                    end=t.end,
                    speaker_id=t.speaker_id,
                    speaker=t.speaker,
                )
            )

    # Apply gentle edge padding without bleeding deeply into neighboring speakers
    plans: List[ASRSegmentPlan] = []
    for i, t in enumerate(split_turns):
        prev_end = split_turns[i - 1].end if i > 0 else 0.0
        next_start = split_turns[i + 1].start if i + 1 < len(split_turns) else duration_seconds
        prev_same = i > 0 and split_turns[i - 1].speaker_id == t.speaker_id
        next_same = (
            i + 1 < len(split_turns) and split_turns[i + 1].speaker_id == t.speaker_id
        )

        left_limit = prev_end if not prev_same else max(0.0, t.start - 0.05)
        right_limit = next_start if not next_same else min(duration_seconds, t.end + 0.05)

        pad_start = max(0.0, min(t.start, max(left_limit, t.start - pad_seconds)))
        pad_end = min(duration_seconds, max(t.end, min(right_limit, t.end + pad_seconds)))

        plans.append(
            ASRSegmentPlan(
                turn_index=i,
                start=t.start,
                end=t.end,
                pad_start=pad_start,
                pad_end=pad_end,
                speaker_id=t.speaker_id,
                speaker=t.speaker,
            )
        )
    return plans


def _extract_metadata_hints(
    episode_dir: Path,
) -> Tuple[Optional[int], Optional[str], Dict[str, Any]]:
    """Read optional speaker count and language hints from metadata.json."""
    meta_path = episode_dir / "metadata.json"
    if not meta_path.exists():
        return None, None, {}
    try:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
    except Exception:
        return None, None, {}

    num_speakers: Optional[int] = None
    speakers = meta.get("speakers_from_shownotes") or []
    # Only pass an explicit speaker-count hint when >= 2 speakers are parsed;
    # many interview podcasts only list the host in podcasters/shownotes.
    if isinstance(speakers, list) and 2 <= len(speakers) <= 4:
        num_speakers = len(speakers)

    lang_primary = str((meta.get("language") or {}).get("primary") or "").lower()
    language: Optional[str] = None
    if lang_primary.startswith("zh"):
        language = "Chinese"
    elif lang_primary.startswith("en"):
        language = "English"

    return num_speakers, language, meta


def _clean_text(text: str) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    # Remove spaces between consecutive CJK characters if introduced
    text = re.sub(r"([\u4e00-\u9fff])\s+([\u4e00-\u9fff])", r"\1\2", text)
    return text


def _is_meaningful_text(text: str) -> bool:
    stripped = re.sub(r"[\s\W_]+", "", text, flags=re.UNICODE)
    return len(stripped) > 0


def _merge_consecutive_same_speaker_turns(
    turns: List[TranscriptTurn],
    *,
    max_merged_duration: float = 45.0,
    max_gap_seconds: float = 1.5,
) -> List[TranscriptTurn]:
    """Merge very short consecutive turns from the same speaker for clean readability."""
    if not turns:
        return []
    merged: List[TranscriptTurn] = [turns[0]]
    for cur in turns[1:]:
        prev = merged[-1]
        gap = cur.start - prev.end
        combined_dur = cur.end - prev.start
        if (
            cur.speaker == prev.speaker
            and gap <= max_gap_seconds
            and combined_dur <= max_merged_duration
            and (prev.end - prev.start < 12.0 or cur.end - cur.start < 12.0)
        ):
            sep = "" if re.search(r"[\u4e00-\u9fff。！？，；：]$", prev.text) else " "
            merged[-1] = TranscriptTurn(
                index=prev.index,
                start=prev.start,
                end=cur.end,
                time=prev.time,
                speaker=prev.speaker,
                text=_clean_text(prev.text + sep + cur.text),
                language=prev.language or cur.language,
            )
        else:
            merged.append(cur)

    for idx, t in enumerate(merged, start=1):
        t.index = idx
    return merged


def _transcribe_plans_batched(
    model: Any,
    plans: Sequence[ASRSegmentPlan],
    waveform: np.ndarray,
    sr: int,
    *,
    language: Optional[str],
    hotwords: Optional[List[str]],
    batch_size: int = 8,
    max_tokens: int = 1024,
    repetition_penalty: float = 1.05,
    verbose: bool = True,
) -> Tuple[List[str], List[str]]:
    """Transcribe prepared audio slices using length-sorted batching on Qwen3-ASR."""
    from mlx_audio.lm.sample_utils import make_logits_processors, make_sampler
    from mlx_audio.stt.utils import merge_hotwords

    n = len(plans)
    texts = [""] * n
    langs = [language or "auto"] * n
    if n == 0:
        return texts, langs

    # Sort indices by slice duration so padded batch items have nearly equal length
    ordered_indices = sorted(
        range(n), key=lambda i: (plans[i].pad_end - plans[i].pad_start)
    )

    inner = getattr(model, "_model", model)
    lang_norm = inner._language_name(language) if language else None
    system_prompt = merge_hotwords(None, hotwords) if hotwords else None

    use_batched = batch_size > 1 and hasattr(inner, "_generate_chunks_batched")
    sampler = make_sampler(0.0, 1.0, 0.0, min_tokens_to_keep=1, top_k=0)
    logits_processors = (
        make_logits_processors(
            repetition_penalty=repetition_penalty, repetition_context_size=100
        )
        if repetition_penalty and repetition_penalty != 1.0
        else None
    )

    done_count = 0
    t_start = time.perf_counter()

    if use_batched:
        for b0 in range(0, n, batch_size):
            batch_idxs = ordered_indices[b0 : b0 + batch_size]
            chunk_pairs = []
            for idx in batch_idxs:
                p = plans[idx]
                s0 = max(0, int(round(p.pad_start * sr)))
                s1 = min(len(waveform), int(round(p.pad_end * sr)))
                audio_slice = waveform[s0:s1]
                if len(audio_slice) < int(0.1 * sr):
                    audio_slice = np.pad(audio_slice, (0, int(0.1 * sr) - len(audio_slice)))
                chunk_pairs.append((audio_slice, p.pad_start))

            batch_texts, _, _, _ = inner._generate_chunks_batched(
                chunk_pairs,
                max_tokens=max_tokens,
                sampler=sampler,
                logits_processors=logits_processors,
                language=lang_norm,
                system_prompt=system_prompt,
                batch_size=len(chunk_pairs),
                verbose=False,
            )

            for idx, raw_text in zip(batch_idxs, batch_texts):
                seg_lang = lang_norm
                txt = raw_text
                if seg_lang is None:
                    seg_lang, txt = inner.extract_language(txt)
                texts[idx] = _clean_text(txt)
                langs[idx] = seg_lang or "unknown"

            _clear_mlx_cache()
            done_count += len(batch_idxs)
            if verbose and (done_count % (batch_size * 4) == 0 or done_count == n):
                elapsed = time.perf_counter() - t_start
                print(
                    f"  [asr] {done_count}/{n} segments transcribed ({elapsed:.1f}s)",
                    flush=True,
                )
    else:
        for idx in ordered_indices:
            p = plans[idx]
            s0 = max(0, int(round(p.pad_start * sr)))
            s1 = min(len(waveform), int(round(p.pad_end * sr)))
            audio_slice = waveform[s0:s1]
            out = model.generate(
                audio_slice,
                max_tokens=max_tokens,
                temperature=0.0,
                repetition_penalty=repetition_penalty,
                language=language,
                hotwords=hotwords,
                verbose=False,
            )
            texts[idx] = _clean_text(out.text)
            if isinstance(out.language, list) and out.language:
                langs[idx] = str(out.language[0] or language or "unknown")
            elif isinstance(out.language, str) and out.language:
                langs[idx] = out.language
            _clear_mlx_cache()
            done_count += 1
            if verbose and (done_count % 20 == 0 or done_count == n):
                elapsed = time.perf_counter() - t_start
                print(
                    f"  [asr] {done_count}/{n} segments transcribed ({elapsed:.1f}s)",
                    flush=True,
                )

    return texts, langs


def render_transcript_markdown(
    payload: Dict[str, Any], metadata: Optional[Dict[str, Any]] = None
) -> str:
    """Render transcript_raw.json payload into clean human-readable Markdown."""
    meta = metadata or {}
    ep_title = (meta.get("episode") or {}).get("title") or payload.get("episode_id") or "Podcast Transcript"
    show_title = (meta.get("podcast") or {}).get("title") or ""
    dur = format_timestamp(float(payload["duration_seconds"]))
    runtime = payload.get("runtime_seconds") or {}

    lines: List[str] = [f"# {ep_title}", ""]
    if show_title:
        lines.append(f"- **Show:** {show_title}")
    lines.append(f"- **Duration:** {dur} ({payload['duration_seconds']:.1f}s)")
    lines.append(f"- **ASR Model:** `{payload['models']['asr']}`")
    lines.append(f"- **Diarization Model:** `{payload['models']['diarization']}`")
    if runtime:
        lines.append(
            f"- **Local Runtime:** total `{runtime.get('total', 0):.1f}s` "
            f"(normalize `{runtime.get('audio_normalize', 0):.1f}s`, "
            f"diarize `{runtime.get('diarization', 0):.1f}s`, "
            f"asr `{runtime.get('asr', 0):.1f}s`)"
        )

    speaker_stats = payload.get("speaker_stats") or []
    if speaker_stats:
        stat_str = " | ".join(
            f"{s['speaker']}: {format_timestamp(s['total_seconds'])} ({s['share_pct']}%)"
            for s in speaker_stats
        )
        lines.append(f"- **Speakers:** {stat_str}")

    lines.extend(["", "---", ""])
    for t in payload["turns"]:
        lines.append(f"**[{t['time']}] {t['speaker']}**")
        lines.append(t["text"])
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def run_transcription_pipeline(
    input_path: Path | str,
    *,
    output_dir: Optional[Path | str] = None,
    asr_backend: str = DEFAULT_ASR_BACKEND,
    asr_model: str = DEFAULT_ASR_MODEL,
    diarization_backend: str = DEFAULT_DIARIZATION_BACKEND,
    diarization_model: Optional[str] = None,
    num_speakers: Optional[int] = None,
    language: Optional[str] = None,
    hotwords: Optional[List[str]] = None,
    use_metadata_hints: bool = True,
    batch_size: int = 8,
    max_chunk_duration: float = 28.0,
    speaker_map: Optional[Dict[str, str]] = None,
    force_diarize: bool = False,
    verbose: bool = True,
) -> Dict[str, Any]:
    """Run full local audio prep -> diarization -> ASR pipeline (MLX or faster-whisper)."""
    t_total_0 = time.perf_counter()

    target = Path(input_path).expanduser().resolve()
    if target.is_dir():
        candidates = [
            target / name
            for name in ("audio.mp3", "audio.m4a", "audio.wav", "audio.mp4")
            if (target / name).exists()
        ]
        if not candidates:
            raise FileNotFoundError(f"No audio file found in directory {target}")
        audio_path = candidates[0]
        episode_dir = target
    else:
        audio_path = target
        episode_dir = target.parent

    out_dir = Path(output_dir).expanduser().resolve() if output_dir else episode_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    meta_num_spk: Optional[int] = None
    meta_lang: Optional[str] = None
    metadata: Dict[str, Any] = {}
    if use_metadata_hints:
        meta_num_spk, meta_lang, metadata = _extract_metadata_hints(episode_dir)

    eff_num_speakers = num_speakers if num_speakers is not None else meta_num_spk
    eff_language = language if language is not None else meta_lang
    # Keep hotwords strictly opt-in (off by default): passing long context lists
    # into Qwen3-ASR's system prompt can cause the decoder to echo the list during
    # pauses or BGM transitions.
    eff_hotwords = [h.strip() for h in hotwords if h.strip()] if hotwords else None

    # Stage 1: Normalize to 16 kHz mono 16-bit PCM WAV
    t_norm_0 = time.perf_counter()
    wav_path = out_dir / "audio_16k.wav"
    wav_path = normalize_to_wav(audio_path, wav_path, sample_rate=16000, channels=1)
    audio_info = probe_audio(wav_path)
    t_norm = time.perf_counter() - t_norm_0
    if verbose:
        print(
            f"[audio] Ready: {wav_path.name} ({audio_info.duration_seconds:.2f}s, "
            f"{audio_info.sample_rate}Hz mono) in {t_norm:.1f}s"
        )

    resolved_asr_backend = resolve_asr_backend(asr_backend)

    # Stage 2: Speaker Diarization (Senko CoreML CAM++ default, Sortformer auto-fallback;
    # gracefully skipped on non-Apple Silicon hosts when using faster-whisper)
    diar_cache = out_dir / "diarization.json"
    t_diar_0 = time.perf_counter()
    diar_result: Optional[DiarizationResult] = None
    diar_model_used = "none"
    try:
        diar_result = diarize_audio(
            wav_path,
            backend=diarization_backend,
            model_id=diarization_model,
            num_speakers=eff_num_speakers,
            cache_path=diar_cache,
            force=force_diarize,
            verbose=verbose,
        )
        # Guard against Senko collapsing same-gender interview voices into a single mega-cluster
        # (leaving e.g. >96% under Speaker 1 and <4% on BGM/outro). Auto-fallback to neural Sortformer.
        top_share = max((s.share_pct for s in diar_result.speaker_stats), default=100.0)
        if (
            diarization_backend == "senko"
            and audio_info.duration_seconds >= 600.0
            and (eff_num_speakers is None or eff_num_speakers >= 2)
            and (len(diar_result.turns) < 10 or top_share >= 96.0)
        ):
            if verbose:
                print(
                    f"[diarize] Senko output looks collapsed ({len(diar_result.turns)} turns, "
                    f"top_share={top_share:.1f}%); falling back to MLX Sortformer v2.1 ..."
                )
            sf_result = diarize_audio(
                wav_path,
                backend="sortformer",
                model_id=None,
                num_speakers=eff_num_speakers,
                cache_path=diar_cache,
                force=True,
                verbose=verbose,
            )
            sf_top = max((s.share_pct for s in sf_result.speaker_stats), default=100.0)
            if len(sf_result.turns) > len(diar_result.turns) and sf_top < top_share:
                diar_result = sf_result
        diar_model_used = diar_result.model_id
    except Exception as exc:
        if resolved_asr_backend != "faster-whisper":
            raise
        if verbose:
            print(f"[diarize] Skipping local Apple Silicon diarization ({exc}); continuing with faster-whisper.")
        diar_result = None
    t_diar = time.perf_counter() - t_diar_0

    # Stage 3: Run selected ASR backend
    t_asr_0 = time.perf_counter()
    if resolved_asr_backend == "faster-whisper":
        raw_turns, asr_model_used = _transcribe_with_faster_whisper(
            wav_path,
            model_name=asr_model,
            language=eff_language,
            diar_turns=diar_result.turns if diar_result else [],
            speaker_map=speaker_map,
            verbose=verbose,
        )
    else:
        assert diar_result is not None
        waveform, sr = load_wav_mono_float32(wav_path, expected_sr=16000)
        plans = _build_asr_plan(
            diar_result.turns,
            waveform,
            sr,
            audio_info.duration_seconds,
            max_chunk_duration=max_chunk_duration,
        )
        if verbose:
            print(
                f"[asr] Prepared {len(plans)} speaker-aware segments "
                f"(from {len(diar_result.turns)} diarized turns; language={eff_language}, "
                f"hotwords={len(eff_hotwords or [])}, batch_size={batch_size})"
            )
            print(f"[asr] Loading {asr_model} ...")

        from mlx_audio.stt import load as load_stt

        stt_model = load_stt(asr_model)
        seg_texts, seg_langs = _transcribe_plans_batched(
            stt_model,
            plans,
            waveform,
            sr,
            language=eff_language,
            hotwords=eff_hotwords,
            batch_size=batch_size,
            verbose=verbose,
        )
        raw_turns = []
        for p, txt, lang in zip(plans, seg_texts, seg_langs):
            if not _is_meaningful_text(txt):
                continue
            spk_label = (speaker_map or {}).get(p.speaker, p.speaker)
            raw_turns.append(
                TranscriptTurn(
                    index=len(raw_turns) + 1,
                    start=round(p.start, 3),
                    end=round(p.end, 3),
                    time=format_timestamp(p.start),
                    speaker=spk_label,
                    text=txt,
                    language=lang,
                )
            )
        asr_model_used = asr_model
    t_asr = time.perf_counter() - t_asr_0

    final_turns = _merge_consecutive_same_speaker_turns(raw_turns)

    # Recompute final speaker stats from transcribed turns
    spk_totals: Dict[str, float] = {}
    spk_counts: Dict[str, int] = {}
    for t in final_turns:
        spk_totals[t.speaker] = spk_totals.get(t.speaker, 0.0) + max(0.0, t.end - t.start)
        spk_counts[t.speaker] = spk_counts.get(t.speaker, 0) + 1
    total_spk_time = sum(spk_totals.values()) or 1.0
    speaker_stats = [
        {
            "speaker": spk,
            "total_seconds": round(spk_totals[spk], 2),
            "share_pct": round(100.0 * spk_totals[spk] / total_spk_time, 1),
            "turn_count": spk_counts[spk],
        }
        for spk in sorted(spk_totals.keys())
    ]

    t_total = time.perf_counter() - t_total_0
    episode_id = str(metadata.get("episode_id") or episode_dir.name)
    payload: Dict[str, Any] = {
        "schema_version": "1.0",
        "episode_id": episode_id,
        "audio_path": str(audio_path),
        "duration_seconds": round(audio_info.duration_seconds, 3),
        "duration_formatted": format_timestamp(audio_info.duration_seconds),
        "language_hint": eff_language,
        "hotwords_used": eff_hotwords or [],
        "models": {
            "diarization": diar_model_used,
            "asr": asr_model_used,
            "asr_backend": resolved_asr_backend,
        },
        "runtime_seconds": {
            "audio_normalize": round(t_norm, 2),
            "diarization": round(t_diar, 2),
            "asr": round(t_asr, 2),
            "total": round(t_total, 2),
            "rtf_total": round(t_total / max(1.0, audio_info.duration_seconds), 4),
        },
        "speaker_stats": speaker_stats,
        "turn_count": len(final_turns),
        "total_chars": sum(len(t.text) for t in final_turns),
        "turns": [t.to_dict() for t in final_turns],
    }

    json_path = out_dir / "transcript_raw.json"
    md_path = out_dir / "transcript_raw.md"
    json_path.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    md_path.write_text(
        render_transcript_markdown(payload, metadata=metadata), encoding="utf-8"
    )

    if verbose:
        print(
            f"[done] Saved {json_path.name} & {md_path.name} | "
            f"{len(final_turns)} turns, {payload['total_chars']} chars | "
            f"total={t_total:.1f}s (RTF={payload['runtime_seconds']['rtf_total']:.3f})"
        )

    return payload


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Run local diarize-first turn-aware Qwen3-ASR transcription."
    )
    parser.add_argument("input", help="Path to audio file or episode directory")
    parser.add_argument("-o", "--output-dir", default=None, help="Output directory")
    parser.add_argument(
        "--asr-backend",
        choices=["auto", "mlx", "faster-whisper"],
        default=DEFAULT_ASR_BACKEND,
        help="ASR backend: auto (MLX on Apple Silicon, faster-whisper elsewhere), mlx, or faster-whisper",
    )
    parser.add_argument("--asr-model", default=DEFAULT_ASR_MODEL)
    parser.add_argument(
        "--diarization-backend",
        choices=["senko", "sortformer"],
        default=DEFAULT_DIARIZATION_BACKEND,
    )
    parser.add_argument("--diarization-model", default=None)
    parser.add_argument("--num-speakers", type=int, default=None)
    parser.add_argument("--language", default=None, help="e.g. Chinese, English, or omit for auto")
    parser.add_argument(
        "--hotwords",
        default=None,
        help="Optional comma-separated hotwords (off by default to avoid prompt echo)",
    )
    parser.add_argument("--batch-size", type=int, default=8)
    parser.add_argument("--max-chunk-duration", type=float, default=28.0)
    parser.add_argument("--no-metadata-hints", action="store_true")
    parser.add_argument("--force-diarize", action="store_true")
    args = parser.parse_args()

    cli_hotwords = (
        [w.strip() for w in args.hotwords.split(",") if w.strip()]
        if args.hotwords
        else None
    )
    run_transcription_pipeline(
        args.input,
        output_dir=args.output_dir,
        asr_backend=args.asr_backend,
        asr_model=args.asr_model,
        diarization_backend=args.diarization_backend,
        diarization_model=args.diarization_model,
        num_speakers=args.num_speakers,
        language=args.language,
        hotwords=cli_hotwords,
        use_metadata_hints=not args.no_metadata_hints,
        batch_size=args.batch_size,
        max_chunk_duration=args.max_chunk_duration,
        force_diarize=args.force_diarize,
        verbose=True,
    )


if __name__ == "__main__":
    main()
