"""Audio probing, normalization, and loading utilities for Apple Silicon."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Optional, Tuple

import numpy as np
import soundfile as sf


@dataclass
class AudioInfo:
    """Basic metadata about a local audio file."""

    path: Path
    duration_seconds: float
    sample_rate: int
    channels: int
    format_name: str = ""
    bitrate_bps: Optional[int] = None


def format_timestamp(seconds: float) -> str:
    """Format seconds as MM:SS (or HH:MM:SS when >= 1 hour), matching Podwise."""
    total_sec = max(0, int(round(seconds)))
    hours, rem = divmod(total_sec, 3600)
    minutes, secs = divmod(rem, 60)
    if hours > 0:
        return f"{hours:02d}:{minutes:02d}:{secs:02d}"
    return f"{minutes:02d}:{secs:02d}"


def _probe_with_afinfo(audio_path: Path) -> Optional[AudioInfo]:
    afinfo = shutil.which("afinfo") or (
        "/usr/bin/afinfo" if os.path.exists("/usr/bin/afinfo") else None
    )
    if not afinfo:
        return None
    proc = subprocess.run(
        [afinfo, str(audio_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return None
    out = proc.stdout

    dur_m = re.search(r"estimated duration:\s*([0-9.]+)\s*sec", out)
    fmt_m = re.search(
        r"Data format:\s*(\d+)\s*ch,\s*(\d+)\s*Hz,\s*([^\n(]+)", out
    )
    br_m = re.search(r"bit rate:\s*(\d+)\s*bits per second", out)
    if not dur_m or not fmt_m:
        return None

    return AudioInfo(
        path=audio_path,
        duration_seconds=float(dur_m.group(1)),
        channels=int(fmt_m.group(1)),
        sample_rate=int(fmt_m.group(2)),
        format_name=fmt_m.group(3).strip(),
        bitrate_bps=int(br_m.group(1)) if br_m else None,
    )


def probe_audio(audio_path: Path | str) -> AudioInfo:
    """Probe audio duration, sample rate, and channels using afinfo or soundfile."""
    path = Path(audio_path).expanduser().resolve()
    if not path.exists():
        raise FileNotFoundError(f"Audio file not found: {path}")

    info = _probe_with_afinfo(path)
    if info is not None:
        return info

    try:
        sf_info = sf.info(str(path))
        return AudioInfo(
            path=path,
            duration_seconds=float(sf_info.duration),
            sample_rate=int(sf_info.samplerate),
            channels=int(sf_info.channels),
            format_name=str(sf_info.format),
        )
    except Exception as exc:
        ffprobe = shutil.which("ffprobe")
        if ffprobe:
            proc = subprocess.run(
                [
                    ffprobe,
                    "-v",
                    "error",
                    "-show_entries",
                    "stream=channels,sample_rate,bit_rate:format=duration,format_name",
                    "-of",
                    "default=noprint_wrappers=1",
                    str(path),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            if proc.returncode == 0:
                kv = {}
                for line in proc.stdout.splitlines():
                    if "=" in line:
                        k, v = line.split("=", 1)
                        kv[k.strip()] = v.strip()
                if "duration" in kv:
                    return AudioInfo(
                        path=path,
                        duration_seconds=float(kv["duration"]),
                        sample_rate=int(kv.get("sample_rate", 16000)),
                        channels=int(kv.get("channels", 1)),
                        format_name=kv.get("format_name", ""),
                        bitrate_bps=(
                            int(kv["bit_rate"])
                            if kv.get("bit_rate", "").isdigit()
                            else None
                        ),
                    )
        raise RuntimeError(f"Unable to probe audio file {path}: {exc}") from exc


def normalize_to_wav(
    input_path: Path | str,
    output_path: Optional[Path | str] = None,
    *,
    sample_rate: int = 16000,
    channels: int = 1,
    overwrite: bool = False,
) -> Path:
    """Convert any supported audio file to 16 kHz mono 16-bit PCM WAV.

    Uses macOS native `/usr/bin/afconvert` first (zero external dependencies,
    fast CoreAudio conversion for MP3/M4A/AAC/WAV/FLAC) and falls back to
    `ffmpeg` for containers such as OGG/Opus/WebM.
    """
    src = Path(input_path).expanduser().resolve()
    if not src.exists():
        raise FileNotFoundError(f"Input audio not found: {src}")

    if output_path is None:
        dst = src.parent / f"{src.stem}_{sample_rate // 1000}k_mono.wav"
    else:
        dst = Path(output_path).expanduser().resolve()

    if dst.exists() and not overwrite:
        try:
            existing = sf.info(str(dst))
            if (
                existing.samplerate == sample_rate
                and existing.channels == channels
                and existing.frames > 0
            ):
                return dst
        except Exception:
            pass

    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp_dst = dst.with_name(f".{dst.stem}.tmp.wav")
    if tmp_dst.exists():
        tmp_dst.unlink()

    afconvert = shutil.which("afconvert") or (
        "/usr/bin/afconvert" if os.path.exists("/usr/bin/afconvert") else None
    )
    errors: list[str] = []

    if afconvert:
        cmd = [
            afconvert,
            "-f",
            "WAVE",
            "-d",
            f"LEI16@{sample_rate}",
            "-c",
            str(channels),
            str(src),
            str(tmp_dst),
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode == 0 and tmp_dst.exists() and tmp_dst.stat().st_size > 44:
            os.replace(tmp_dst, dst)
            return dst
        errors.append(
            f"afconvert failed (rc={proc.returncode}): {(proc.stderr or proc.stdout).strip()}"
        )
        if tmp_dst.exists():
            tmp_dst.unlink()

    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg:
        cmd = [
            ffmpeg,
            "-y",
            "-v",
            "error",
            "-i",
            str(src),
            "-ac",
            str(channels),
            "-ar",
            str(sample_rate),
            "-c:a",
            "pcm_s16le",
            str(tmp_dst),
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode == 0 and tmp_dst.exists() and tmp_dst.stat().st_size > 44:
            os.replace(tmp_dst, dst)
            return dst
        errors.append(
            f"ffmpeg failed (rc={proc.returncode}): {(proc.stderr or proc.stdout).strip()}"
        )
        if tmp_dst.exists():
            tmp_dst.unlink()

    detail = "; ".join(errors) if errors else "Neither afconvert nor ffmpeg found."
    raise RuntimeError(f"Failed to normalize audio {src} -> {dst}: {detail}")


def load_wav_mono_float32(
    wav_path: Path | str, *, expected_sr: int = 16000
) -> Tuple[np.ndarray, int]:
    """Load a mono float32 waveform array from a normalized WAV file."""
    path = Path(wav_path).expanduser().resolve()
    data, sr = sf.read(str(path), dtype="float32", always_2d=False)
    if data.ndim > 1:
        data = np.mean(data, axis=-1, dtype=np.float32)
    if expected_sr and sr != expected_sr:
        raise ValueError(
            f"Expected sample rate {expected_sr} Hz, got {sr} Hz for {path}"
        )
    return np.ascontiguousarray(data, dtype=np.float32), int(sr)
