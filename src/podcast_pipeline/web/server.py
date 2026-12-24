"""Zero-dependency local Web Server & REST API for Local Podwise.

Uses Python standard library `ThreadingHTTPServer` only (no Flask, FastAPI,
Node.js, or external packages). Binds to `127.0.0.1` by default, enforces strict
path-traversal containment on episode IDs and static files, streams local audio
with HTTP `Range` (`206 Partial Content`), provides cross-episode full-text
search, background ingest/transcribe/synthesize jobs, and 1-click exports.
"""

from __future__ import annotations

from datetime import datetime, timezone
import base64
import hmac
import html as html_lib
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import mimetypes
import os
from pathlib import Path
import re
import threading
import traceback
from typing import Any, BinaryIO, Dict, List, Optional, Tuple
from urllib.parse import parse_qs, unquote, urlsplit
import uuid
import webbrowser

from podcast_pipeline import render_notion_md
from podcast_pipeline.web.demo_data import (
    DEMO_EPISODE_ID,
    DEMO_ZH_EPISODE_ID,
    get_demo_audio_bytes,
    get_demo_episodes,
)

STATIC_DIR = Path(__file__).resolve().parent / "static"
EPISODE_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$")
AUDIO_CANDIDATE_NAMES = (
    "audio.m4a",
    "audio.mp3",
    "audio.wav",
    "audio.mp4",
    "audio.aac",
    "audio.ogg",
    "audio.opus",
    "audio.flac",
)
AUDIO_MIME_TYPES = {
    ".m4a": "audio/mp4",
    ".mp4": "audio/mp4",
    ".mp3": "audio/mpeg",
    ".wav": "audio/wav",
    ".aac": "audio/aac",
    ".ogg": "audio/ogg",
    ".opus": "audio/opus",
    ".flac": "audio/flac",
}
STATIC_MIME_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "application/javascript; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".ico": "image/x-icon",
    ".json": "application/json; charset=utf-8",
}
STREAM_CHUNK_SIZE = 65_536
MAX_JSON_BODY_BYTES = 65_536


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _first_nonempty(d: Dict[str, Any], keys: Tuple[str, ...]) -> str:
    for k in keys:
        val = d.get(k)
        if isinstance(val, str) and val.strip():
            return val.strip()
    return ""


def _safe_filename_slug(text: str, fallback: str = "episode") -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "-", (text or "").strip()).strip("-.")
    if not cleaned:
        return fallback
    return cleaned[:72]


def is_valid_episode_id(raw_id: str) -> bool:
    """Strictly validate episode ID to prevent any path traversal."""
    if not raw_id or "/" in raw_id or "\\" in raw_id or ".." in raw_id:
        return False
    return bool(EPISODE_ID_RE.match(raw_id))


def _resolve_episode_dir(episodes_dir: Path, episode_id: str) -> Optional[Path]:
    """Return resolved episode directory inside `episodes_dir`, or None if invalid/outside."""
    if not is_valid_episode_id(episode_id):
        return None
    root = episodes_dir.resolve()
    candidate = (root / episode_id).resolve()
    try:
        if not candidate.is_relative_to(root) or candidate == root:
            return None
    except AttributeError:  # pragma: no cover
        if str(root) not in str(candidate):
            return None
    if not candidate.is_dir():
        return None
    return candidate


def _read_json_if_exists(path: Path) -> Optional[Dict[str, Any]]:
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def _extract_raw_turns(transcript_raw: Optional[Dict[str, Any]]) -> List[Dict[str, Any]]:
    if not transcript_raw:
        return []
    raw_turns = (
        transcript_raw.get("turns")
        or transcript_raw.get("transcript")
        or transcript_raw.get("transcripts")
        or []
    )
    return [t for t in raw_turns if isinstance(t, dict)]


def _normalize_turn(turn: Dict[str, Any], idx: int) -> Dict[str, Any]:
    speaker = (_first_nonempty(turn, ("speaker", "name")) or "Speaker").rstrip(":： ")
    text = _first_nonempty(turn, ("text", "content", "original"))
    translation = _first_nonempty(turn, ("translation", "zh", "text_zh")) or None
    raw_start = turn.get("start")
    if raw_start is None:
        raw_start = render_notion_md.parse_seconds(turn.get("time") or turn.get("timestamp"))
    start_sec = float(raw_start) if raw_start is not None else 0.0
    raw_end = turn.get("end")
    end_sec = float(raw_end) if raw_end is not None else start_sec
    ts = render_notion_md.format_hhmmss(
        turn.get("time") if turn.get("time") is not None else start_sec
    )
    return {
        "index": int(turn.get("index", idx + 1)),
        "speaker": speaker,
        "time": ts,
        "start": round(start_sec, 2),
        "end": round(end_sec, 2),
        "text": text,
        "translation": translation,
    }


def normalize_notes_for_ui(
    notes: Optional[Dict[str, Any]],
    metadata: Optional[Dict[str, Any]] = None,
    fallback_transcript: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """Normalize any `notes.json` variant (or transcript-only fallback) into canonical UI shape."""
    meta = metadata or {}
    # Delegate to backend-architect's helper if installed, then ensure UI invariants
    raw_notes: Dict[str, Any] = dict(notes or {})
    try:
        from podcast_pipeline import synthesize as _synth_mod  # type: ignore

        if hasattr(_synth_mod, "normalize_notes_for_ui") and notes:
            normalized = _synth_mod.normalize_notes_for_ui(
                raw_notes, meta, fallback_transcript=fallback_transcript
            )
            if isinstance(normalized, dict):
                raw_notes = normalized
    except Exception:
        pass

    bilingual = render_notion_md.detect_bilingual(meta, raw_notes) if raw_notes else False

    # 1. Summary
    raw_sum = raw_notes.get("summary")
    if isinstance(raw_sum, dict):
        sum_text = _first_nonempty(raw_sum, ("text", "original", "content", "en"))
        sum_zh = _first_nonempty(raw_sum, ("translation", "zh", "text_zh", "translated")) or None
    elif isinstance(raw_sum, str):
        sum_text = raw_sum.strip()
        sum_zh = (
            _first_nonempty(raw_notes, ("summary_zh", "summary_translation", "summary_translated"))
            or None
        )
    else:
        sum_text = ""
        sum_zh = None

    # 2. Takeaways
    takeaways: List[Dict[str, Any]] = []
    parallel_tk_zh = raw_notes.get("takeaways_translated") or []
    for idx, item in enumerate(raw_notes.get("takeaways") or []):
        if isinstance(item, str) and item.strip():
            zh = str(parallel_tk_zh[idx]).strip() if idx < len(parallel_tk_zh) and parallel_tk_zh[idx] else None
            takeaways.append({"text": item.strip(), "translation": zh})
        elif isinstance(item, dict):
            txt = _first_nonempty(item, ("text", "original", "content", "en"))
            zh = _first_nonempty(item, ("translation", "zh", "text_zh", "translated")) or None
            if not zh and idx < len(parallel_tk_zh) and parallel_tk_zh[idx]:
                zh = str(parallel_tk_zh[idx]).strip()
            if txt:
                takeaways.append({"text": txt, "translation": zh})

    # 3. Q&As
    qas: List[Dict[str, Any]] = []
    for item in (raw_notes.get("qas") or raw_notes.get("qa") or []):
        if not isinstance(item, dict):
            continue
        q = _first_nonempty(item, ("question", "q"))
        a = _first_nonempty(item, ("answer", "a"))
        if not q and not a:
            continue
        q_zh = _first_nonempty(item, ("question_zh", "question_translation", "question_translated", "q_zh")) or None
        a_zh = _first_nonempty(item, ("answer_zh", "answer_translation", "answer_translated", "a_zh")) or None
        raw_ts = item.get("timestamp") or item.get("time")
        ts = render_notion_md.format_hhmmss(raw_ts) if raw_ts else None
        start_sec = render_notion_md.parse_seconds(raw_ts) if raw_ts else None
        qas.append(
            {
                "question": q,
                "question_zh": q_zh,
                "answer": a,
                "answer_zh": a_zh,
                "question_speaker": _first_nonempty(item, ("question_speaker",)) or None,
                "answer_speaker": _first_nonempty(item, ("answer_speaker",)) or None,
                "timestamp": ts,
                "start": round(start_sec, 2) if start_sec is not None else None,
            }
        )

    # 4. Keywords
    keywords: List[Dict[str, Any]] = []
    for item in raw_notes.get("keywords") or []:
        if not isinstance(item, dict):
            continue
        term = _first_nonempty(item, ("term", "key", "word", "name"))
        desc = _first_nonempty(item, ("description", "desc", "definition"))
        if not term and not desc:
            continue
        term_zh = _first_nonempty(item, ("term_zh", "term_translation", "key_zh", "translation")) or None
        desc_zh = _first_nonempty(item, ("description_zh", "description_translation", "desc_zh", "desc_translated")) or None
        keywords.append(
            {
                "term": term,
                "description": desc,
                "term_zh": term_zh,
                "description_zh": desc_zh,
                "category": _first_nonempty(item, ("category",)) or None,
            }
        )

    # 5. Highlights
    highlights: List[Dict[str, Any]] = []
    for item in raw_notes.get("highlights") or []:
        if not isinstance(item, dict):
            continue
        txt = _first_nonempty(item, ("text", "content", "quote"))
        if not txt:
            continue
        raw_t = item.get("time") if item.get("time") is not None else item.get("timestamp", item.get("start"))
        raw_start = item.get("start") if item.get("start") is not None else item.get("start_seconds")
        if raw_start is None:
            raw_start = render_notion_md.parse_seconds(raw_t)
        start_sec = float(raw_start) if raw_start is not None else 0.0
        ts = render_notion_md.format_hhmmss(raw_t if raw_t is not None else start_sec)
        zh = _first_nonempty(item, ("translation", "zh", "text_zh", "content_zh")) or None
        highlights.append(
            {
                "time": ts,
                "start": round(start_sec, 2),
                "speaker": _first_nonempty(item, ("speaker",)) or None,
                "text": txt,
                "translation": zh,
            }
        )

    # 6. Mindmap (strict 2-level tree)
    mindmap: List[Dict[str, Any]] = []
    raw_parts = raw_notes.get("mindmap") or raw_notes.get("mindmap_parts") or []
    raw_parts_zh = raw_notes.get("mindmap_zh") or raw_notes.get("mindmap_parts_translated") or []
    for p_idx, part in enumerate(raw_parts):
        if not isinstance(part, dict):
            continue
        part_zh_obj = raw_parts_zh[p_idx] if p_idx < len(raw_parts_zh) and isinstance(raw_parts_zh[p_idx], dict) else {}
        p_title = _first_nonempty(part, ("title", "name"))
        p_title_zh = (
            _first_nonempty(part, ("title_zh", "title_translation", "title_translated"))
            or _first_nonempty(part_zh_obj, ("title", "name"))
            or None
        )
        chapters_mm: List[Dict[str, Any]] = []
        raw_chs = part.get("chapters") or part.get("children") or []
        raw_chs_zh = part_zh_obj.get("chapters") or part_zh_obj.get("children") or []
        for c_idx, ch in enumerate(raw_chs):
            ch_zh_obj = raw_chs_zh[c_idx] if c_idx < len(raw_chs_zh) and isinstance(raw_chs_zh[c_idx], dict) else {}
            if isinstance(ch, str) and ch.strip():
                chapters_mm.append(
                    {"title": ch.strip(), "title_zh": None, "bullets": []}
                )
                continue
            if not isinstance(ch, dict):
                continue
            c_title = _first_nonempty(ch, ("title", "name"))
            c_title_zh = (
                _first_nonempty(ch, ("title_zh", "title_translation", "title_translated"))
                or _first_nonempty(ch_zh_obj, ("title", "name"))
                or None
            )
            bullets_out: List[Dict[str, Any]] = []
            raw_bs = ch.get("bullets") or ch.get("items") or ch.get("children") or []
            raw_bs_zh = ch_zh_obj.get("bullets") or ch_zh_obj.get("items") or ch_zh_obj.get("children") or []
            for b_idx, b in enumerate(raw_bs):
                b_zh_fallback = raw_bs_zh[b_idx] if b_idx < len(raw_bs_zh) else None
                if isinstance(b, str) and b.strip():
                    zh_txt = b_zh_fallback.strip() if isinstance(b_zh_fallback, str) and b_zh_fallback.strip() else None
                    bullets_out.append({"text": b.strip(), "translation": zh_txt})
                elif isinstance(b, dict):
                    b_txt = _first_nonempty(b, ("text", "original", "content", "title"))
                    b_zh = _first_nonempty(b, ("translation", "zh", "text_zh")) or None
                    if not b_zh and isinstance(b_zh_fallback, str) and b_zh_fallback.strip():
                        b_zh = b_zh_fallback.strip()
                    elif not b_zh and isinstance(b_zh_fallback, dict):
                        b_zh = _first_nonempty(b_zh_fallback, ("text", "title")) or None
                    if b_txt:
                        bullets_out.append({"text": b_txt, "translation": b_zh})
            if c_title or bullets_out:
                chapters_mm.append(
                    {
                        "title": c_title,
                        "title_zh": c_title_zh,
                        "bullets": bullets_out,
                    }
                )
        if p_title or chapters_mm:
            mindmap.append(
                {
                    "title": p_title,
                    "title_zh": p_title_zh,
                    "chapters": chapters_mm,
                }
            )

    # 7. Chapters & Transcript turns
    extracted_chapters = render_notion_md._extract_chapters_with_turns(
        raw_notes, fallback_transcript=fallback_transcript
    )
    chapters_out: List[Dict[str, Any]] = []
    turn_counter = 0
    for ch in extracted_chapters:
        if not isinstance(ch, dict):
            continue
        raw_ts = ch.get("time")
        if raw_ts is None:
            raw_ts = ch.get("timestamp", ch.get("start", ch.get("start_seconds")))
        raw_start = ch.get("start") if ch.get("start") is not None else ch.get("start_seconds")
        if raw_start is None:
            raw_start = render_notion_md.parse_seconds(raw_ts)
        ch_start = float(raw_start) if raw_start is not None else 0.0
        ch_ts = render_notion_md.format_hhmmss(raw_ts if raw_ts is not None else ch_start)

        raw_turns = ch.get("turns") or ch.get("transcript") or []
        norm_turns: List[Dict[str, Any]] = []
        for t in raw_turns:
            if not isinstance(t, dict):
                continue
            nt = _normalize_turn(t, turn_counter)
            if nt["text"]:
                norm_turns.append(nt)
                turn_counter += 1
        # Backfill turn start timestamps if notes.json omitted them (approximate interpolation)
        if norm_turns and all(t["start"] == 0.0 for t in norm_turns) and ch_start > 0:
            for idx_t, nt in enumerate(norm_turns):
                nt["start"] = round(ch_start + idx_t * 25.0, 2)
                nt["time"] = render_notion_md.format_hhmmss(nt["start"])

        chapters_out.append(
            {
                "title": _first_nonempty(ch, ("title", "name")) or "Full Transcript",
                "title_zh": _first_nonempty(ch, ("title_zh", "title_translation", "title_translated")) or None,
                "time": ch_ts,
                "start": round(ch_start, 2),
                "summary": _first_nonempty(ch, ("summary", "description")),
                "summary_zh": _first_nonempty(ch, ("summary_zh", "summary_translation", "summary_translated")) or None,
                "turns": norm_turns,
            }
        )

    # Re-check bilingual in case any normalized block carries translation
    if not bilingual:
        bilingual = bool(
            sum_zh
            or any(t.get("translation") for t in takeaways)
            or any(q.get("question_zh") or q.get("answer_zh") for q in qas)
            or any(h.get("translation") for h in highlights)
            or any(t.get("translation") for c in chapters_out for t in c.get("turns") or [])
        )

    speakers_seen: List[str] = []
    speaker_map = raw_notes.get("speaker_map") if isinstance(raw_notes.get("speaker_map"), dict) else {}
    for name in speaker_map.values():
        s = str(name or "").strip()
        if s and s not in speakers_seen:
            speakers_seen.append(s)
    for ch in chapters_out:
        for t in ch.get("turns") or []:
            s = str(t.get("speaker") or "").strip()
            if s and s not in speakers_seen:
                speakers_seen.append(s)
    if not speakers_seen:
        for sp in meta.get("speakers_from_shownotes") or []:
            if isinstance(sp, dict) and sp.get("name"):
                s = str(sp["name"]).strip()
                if s and s not in speakers_seen:
                    speakers_seen.append(s)

    target_language = raw_notes.get("target_language")
    if not target_language:
        if bilingual:
            target_language = "zh"
        else:
            target_language = None

    return {
        "schema_version": str(raw_notes.get("schema_version") or "1.0"),
        "episode_id": str(raw_notes.get("episode_id") or meta.get("episode_id") or ""),
        "is_bilingual": bilingual,
        "target_language": target_language,
        "speaker_map": speaker_map,
        "speakers": speakers_seen,
        "summary": {"text": sum_text, "translation": sum_zh},
        "takeaways": takeaways,
        "qas": qas,
        "keywords": keywords,
        "highlights": highlights,
        "mindmap": mindmap,
        "chapters": chapters_out,
    }


def _find_episode_audio_file(episode_dir: Path, metadata: Optional[Dict[str, Any]] = None) -> Optional[Path]:
    """Locate local audio file safely inside `episode_dir`."""
    root = episode_dir.resolve()
    for name in AUDIO_CANDIDATE_NAMES:
        cand = (root / name).resolve()
        if cand.is_file() and cand.is_relative_to(root):
            return cand
    # Check metadata.audio.local_path only if it resolves inside episode_dir
    if metadata and isinstance(metadata.get("audio"), dict):
        lp = metadata["audio"].get("local_path")
        if isinstance(lp, str) and lp.strip():
            cand = Path(lp).expanduser().resolve()
            if cand.is_file() and cand.is_relative_to(root):
                return cand
    return None


def _episode_summary_card(
    episode_id: str,
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    *,
    status: str,
    has_audio: bool,
    is_demo: bool,
) -> Dict[str, Any]:
    ep = metadata.get("episode") if isinstance(metadata.get("episode"), dict) else {}
    pod = metadata.get("podcast") if isinstance(metadata.get("podcast"), dict) else {}
    lang = metadata.get("language") if isinstance(metadata.get("language"), dict) else {}
    dur = int(ep.get("duration_seconds") or 0)
    if not dur and isinstance(metadata.get("audio"), dict):
        dur = int(round(float(metadata["audio"].get("measured_duration_seconds") or 0)))

    summary_text = ""
    if isinstance(notes.get("summary"), dict):
        summary_text = str(notes["summary"].get("text") or "")
    one_line = summary_text.split("\n")[0][:180].strip() if summary_text else ""

    turn_count = sum(len(ch.get("turns") or []) for ch in (notes.get("chapters") or []))
    return {
        "episode_id": episode_id,
        "title": str(ep.get("title") or metadata.get("title") or episode_id),
        "podcast_title": str(pod.get("title") or metadata.get("podcast_title") or "Local Podcast"),
        "source_platform": str(metadata.get("source_platform") or "local"),
        "canonical_url": str(metadata.get("canonical_url") or ""),
        "published_date": str(
            ep.get("pub_date_cst") or ep.get("pub_date_utc") or metadata.get("fetched_at_utc") or ""
        )[:10],
        "duration_seconds": dur,
        "duration_formatted": str(
            ep.get("duration_formatted") or render_notion_md.format_hhmmss(dur)
        ),
        "cover_url": ep.get("cover_url") or pod.get("cover_url") or None,
        "is_bilingual": bool(notes.get("is_bilingual", lang.get("is_bilingual", False))),
        "primary_language": str(lang.get("primary") or ("en" if notes.get("is_bilingual") else "zh-CN")),
        "target_language": notes.get("target_language") or ("zh" if notes.get("is_bilingual") else None),
        "speakers": list(notes.get("speakers") or []),
        "status": status,
        "has_audio": has_audio,
        "is_demo": is_demo,
        "one_line_summary": one_line,
        "chapter_count": len(notes.get("chapters") or []),
        "turn_count": turn_count,
        "takeaway_count": len(notes.get("takeaways") or []),
        "highlight_count": len(notes.get("highlights") or []),
    }


# ---------------------------------------------------------------------------
# Built-in fallback exporters (used only if podcast_pipeline.exporters isn't loaded)
# ---------------------------------------------------------------------------


def _format_srt_ts(seconds: float, *, vtt: bool = False) -> str:
    ms_total = max(0, int(round(seconds * 1000)))
    hours, rem = divmod(ms_total, 3_600_000)
    mins, rem = divmod(rem, 60_000)
    secs, ms = divmod(rem, 1000)
    sep = "." if vtt else ","
    return f"{hours:02d}:{mins:02d}:{secs:02d}{sep}{ms:03d}"


def _fallback_export_subtitles(notes: Dict[str, Any], *, vtt: bool = False) -> str:
    turns: List[Dict[str, Any]] = []
    for ch in notes.get("chapters") or []:
        for t in ch.get("turns") or []:
            turns.append(t)
    lines: List[str] = ["WEBVTT", ""] if vtt else []
    for idx, t in enumerate(turns, start=1):
        start = float(t.get("start") or 0.0)
        end = float(t.get("end") or (start + 4.0))
        if end <= start:
            end = start + 4.0
        speaker = t.get("speaker") or "Speaker"
        body = f"[{speaker}] {t.get('text', '')}"
        if t.get("translation"):
            body += f"\n{t['translation']}"
        if not vtt:
            lines.append(str(idx))
        lines.append(f"{_format_srt_ts(start, vtt=vtt)} --> {_format_srt_ts(end, vtt=vtt)}")
        lines.append(body)
        lines.append("")
    return "\n".join(lines).strip() + "\n"


def _fallback_export_obsidian(metadata: Dict[str, Any], notes: Dict[str, Any]) -> str:
    ep = metadata.get("episode") if isinstance(metadata.get("episode"), dict) else {}
    pod = metadata.get("podcast") if isinstance(metadata.get("podcast"), dict) else {}
    title = str(ep.get("title") or notes.get("episode_id") or "Podcast Episode").replace('"', "'")
    show = str(pod.get("title") or "Podcast").replace('"', "'")
    lines = [
        "---",
        f'title: "{title}"',
        f'podcast: "{show}"',
        f'source: "{metadata.get("source_platform", "local")}"',
        f'url: "{metadata.get("canonical_url", "")}"',
        f'duration: "{ep.get("duration_formatted", "")}"',
        f"bilingual: {str(bool(notes.get('is_bilingual'))).lower()}",
        "tags: [podcast, local-podwise]",
        "---",
        "",
        f"# {title}",
        "",
    ]
    if notes.get("summary", {}).get("text"):
        lines.append("> [!summary] Summary")
        for para in str(notes["summary"]["text"]).split("\n\n"):
            lines.append(f"> {para.strip()}")
        if notes["summary"].get("translation"):
            lines.append(">")
            for para in str(notes["summary"]["translation"]).split("\n\n"):
                lines.append(f"> {para.strip()}")
        lines.append("")
    if notes.get("takeaways"):
        lines.append("## Takeaways\n")
        for tk in notes["takeaways"]:
            lines.append(f"- {tk['text']}")
            if tk.get("translation"):
                lines.append(f"  - *{tk['translation']}*")
        lines.append("")
    if notes.get("highlights"):
        lines.append("## Highlights\n")
        for hl in notes["highlights"]:
            lines.append(f"> [!quote] {hl.get('time', '00:00:00')} — {hl.get('speaker') or ''}")
            lines.append(f"> {hl['text']}")
            if hl.get("translation"):
                lines.append(f"> *{hl['translation']}*")
            lines.append("")
    if notes.get("chapters"):
        lines.append("## Transcript\n")
        for ch in notes["chapters"]:
            lines.append(f"### {ch.get('time', '00:00:00')} {ch.get('title', '')}\n")
            for t in ch.get("turns") or []:
                lines.append(f"**{t.get('speaker', 'Speaker')}** (`{t.get('time', '')}`): {t.get('text', '')}")
                if t.get("translation"):
                    lines.append(f"> {t['translation']}")
                lines.append("")
    return "\n".join(lines).strip() + "\n"


def _fallback_export_html(metadata: Dict[str, Any], notes: Dict[str, Any]) -> str:
    ep = metadata.get("episode") if isinstance(metadata.get("episode"), dict) else {}
    pod = metadata.get("podcast") if isinstance(metadata.get("podcast"), dict) else {}
    title = html_lib.escape(str(ep.get("title") or "Podcast Episode"))
    show = html_lib.escape(str(pod.get("title") or "Local Podwise"))
    parts = [
        "<!doctype html><html lang='en'><head><meta charset='utf-8'>",
        f"<title>{title}</title>",
        "<style>body{font-family:-apple-system,BlinkMacSystemFont,Inter,sans-serif;max-width:820px;margin:40px auto;padding:0 24px;line-height:1.7;color:#111827}"
        ".zh{background:#F4F0FF;border-left:3px solid #7C3AED;padding:10px 14px;border-radius:8px;color:#3B1F7A;margin:8px 0 16px}"
        "h1{font-size:28px;margin-bottom:4px}.meta{color:#6B7280;margin-bottom:28px}blockquote{border-left:3px solid #D1D5DB;margin:12px 0;padding-left:14px}</style>",
        f"</head><body><h1>{title}</h1><div class='meta'>{show}</div>",
    ]
    if notes.get("summary", {}).get("text"):
        parts.append(f"<h2>Summary</h2><p>{html_lib.escape(notes['summary']['text'])}</p>")
        if notes["summary"].get("translation"):
            parts.append(f"<div class='zh'>{html_lib.escape(notes['summary']['translation'])}</div>")
    if notes.get("takeaways"):
        parts.append("<h2>Takeaways</h2><ul>")
        for tk in notes["takeaways"]:
            parts.append(f"<li>{html_lib.escape(tk['text'])}")
            if tk.get("translation"):
                parts.append(f"<div class='zh'>{html_lib.escape(tk['translation'])}</div>")
            parts.append("</li>")
        parts.append("</ul>")
    parts.append("</body></html>")
    return "".join(parts)


def export_episode_content(
    fmt: str,
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    fallback_transcript: Optional[List[Dict[str, Any]]] = None,
) -> Tuple[bytes, str, str]:
    """Export episode in requested format. Returns `(content_bytes, content_type, ext)`."""
    fmt_clean = fmt.lower().strip()
    exporters_mod = None
    try:
        from podcast_pipeline import exporters as _exp  # type: ignore

        exporters_mod = _exp
    except Exception:
        exporters_mod = None

    if fmt_clean == "obsidian":
        if exporters_mod and hasattr(exporters_mod, "export_obsidian"):
            text = exporters_mod.export_obsidian(
                metadata, notes, fallback_transcript=fallback_transcript
            )
        else:
            text = _fallback_export_obsidian(metadata, notes)
        return text.encode("utf-8"), "text/markdown; charset=utf-8", "md"

    if fmt_clean in ("notion", "notion-md"):
        if exporters_mod and hasattr(exporters_mod, "export_notion_markdown"):
            text = exporters_mod.export_notion_markdown(
                metadata, notes, fallback_transcript=fallback_transcript
            )
        else:
            text, _, _ = render_notion_md.render_document_and_chunks(
                metadata, notes, fallback_transcript=fallback_transcript
            )
        return text.encode("utf-8"), "text/markdown; charset=utf-8", "md"

    if fmt_clean == "srt":
        if exporters_mod and hasattr(exporters_mod, "export_srt"):
            text = exporters_mod.export_srt(notes)
        else:
            text = _fallback_export_subtitles(notes, vtt=False)
        return text.encode("utf-8"), "application/x-subrip; charset=utf-8", "srt"

    if fmt_clean == "vtt":
        if exporters_mod and hasattr(exporters_mod, "export_vtt"):
            text = exporters_mod.export_vtt(notes)
        else:
            text = _fallback_export_subtitles(notes, vtt=True)
        return text.encode("utf-8"), "text/vtt; charset=utf-8", "vtt"

    if fmt_clean == "html":
        if exporters_mod and hasattr(exporters_mod, "export_standalone_html"):
            text = exporters_mod.export_standalone_html(
                metadata, notes, fallback_transcript=fallback_transcript
            )
        else:
            text = _fallback_export_html(metadata, notes)
        return text.encode("utf-8"), "text/html; charset=utf-8", "html"

    if fmt_clean == "markdown":
        if exporters_mod and hasattr(exporters_mod, "export_clean_markdown"):
            text = exporters_mod.export_clean_markdown(
                metadata, notes, fallback_transcript=fallback_transcript
            )
        else:
            text = _fallback_export_obsidian(metadata, notes)
        return text.encode("utf-8"), "text/markdown; charset=utf-8", "md"

    if fmt_clean == "logseq":
        if exporters_mod and hasattr(exporters_mod, "export_logseq"):
            text = exporters_mod.export_logseq(
                metadata, notes, fallback_transcript=fallback_transcript
            )
        else:
            text = _fallback_export_obsidian(metadata, notes)
        return text.encode("utf-8"), "text/markdown; charset=utf-8", "md"

    if fmt_clean == "anki":
        if exporters_mod and hasattr(exporters_mod, "export_anki_tsv"):
            text = exporters_mod.export_anki_tsv(
                metadata, notes, fallback_transcript=fallback_transcript
            )
            return text.encode("utf-8"), "text/tab-separated-values; charset=utf-8", "tsv"
        raise ValueError("Anki exporter unavailable")

    if fmt_clean == "readwise-csv":
        if exporters_mod and hasattr(exporters_mod, "export_readwise_csv"):
            text = exporters_mod.export_readwise_csv(
                metadata, notes, fallback_transcript=fallback_transcript
            )
            return text.encode("utf-8"), "text/csv; charset=utf-8", "csv"
        raise ValueError("Readwise CSV exporter unavailable")

    if fmt_clean == "tana":
        if exporters_mod and hasattr(exporters_mod, "export_tana"):
            text = exporters_mod.export_tana(
                metadata, notes, fallback_transcript=fallback_transcript
            )
            return text.encode("utf-8"), "text/plain; charset=utf-8", "txt"
        raise ValueError("Tana exporter unavailable")

    if fmt_clean == "json":
        payload = {"metadata": metadata, "notes": notes}
        text = json.dumps(payload, ensure_ascii=False, indent=2) + "\n"
        return text.encode("utf-8"), "application/json; charset=utf-8", "json"

    raise ValueError(f"Unsupported export format: {fmt}")


# ---------------------------------------------------------------------------
# Episode Q&A Grounded Fallback & Feeds Bridge (v0.2.0)
# ---------------------------------------------------------------------------

_EN_STOPWORDS = frozenset(
    {
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are",
        "was", "were", "be", "been", "being", "that", "this", "these", "those", "it", "its",
        "as", "at", "by", "from", "about", "into", "what", "why", "how", "when", "where",
        "who", "which", "do", "does", "did", "can", "could", "should", "would", "they",
        "their", "them", "we", "our", "you", "your", "i", "me", "my", "episode", "podcast",
    }
)


def _tokenize_bilingual(text: str) -> List[str]:
    """Tokenize mixed English + CJK text into normalized search tokens & CJK bigrams."""
    s = (text or "").lower()
    tokens: List[str] = []
    for word in re.findall(r"[a-z0-9][a-z0-9_.-]*", s):
        if len(word) >= 2 and word not in _EN_STOPWORDS:
            tokens.append(word)
    for run in re.findall(r"[\u4e00-\u9fff]+", s):
        if len(run) == 1:
            tokens.append(run)
        else:
            for i in range(len(run) - 1):
                tokens.append(run[i : i + 2])
    return tokens


def _fallback_ask_episode(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    question: str,
    *,
    top_k: int = 5,
) -> Dict[str, Any]:
    """Pure-stdlib grounded extractive answer with clickable `[HH:MM:SS]` citations."""
    q = (question or "").strip()
    q_tokens = _tokenize_bilingual(q)
    q_set = set(q_tokens)
    q_is_zh = bool(re.search(r"[\u4e00-\u9fff]", q))

    candidates: List[Dict[str, Any]] = []

    for qa in notes.get("qas") or []:
        blob = " ".join(filter(None, [qa.get("question"), qa.get("answer"), qa.get("question_zh"), qa.get("answer_zh")]))
        ans = (qa.get("answer_zh") if q_is_zh and qa.get("answer_zh") else qa.get("answer")) or ""
        candidates.append(
            {
                "kind": "qa",
                "boost": 1.45,
                "time": qa.get("timestamp") or "00:00:00",
                "start": float(qa.get("start") or 0.0),
                "speaker": qa.get("answer_speaker") or qa.get("question_speaker") or "Host",
                "snippet": ans,
                "blob": blob,
            }
        )

    for hl in notes.get("highlights") or []:
        blob = " ".join(filter(None, [hl.get("text"), hl.get("translation"), hl.get("speaker")]))
        txt = (hl.get("translation") if q_is_zh and hl.get("translation") else hl.get("text")) or ""
        candidates.append(
            {
                "kind": "highlight",
                "boost": 1.35,
                "time": hl.get("time") or "00:00:00",
                "start": float(hl.get("start") or 0.0),
                "speaker": hl.get("speaker") or "Speaker",
                "snippet": txt,
                "blob": blob,
            }
        )

    for ch in notes.get("chapters") or []:
        for t in ch.get("turns") or []:
            blob = " ".join(filter(None, [t.get("text"), t.get("translation"), t.get("speaker"), ch.get("title")]))
            txt = (t.get("translation") if q_is_zh and t.get("translation") else t.get("text")) or ""
            candidates.append(
                {
                    "kind": "turn",
                    "boost": 1.25,
                    "time": t.get("time") or ch.get("time") or "00:00:00",
                    "start": float(t.get("start") or ch.get("start") or 0.0),
                    "speaker": t.get("speaker") or "Speaker",
                    "snippet": txt,
                    "blob": blob,
                }
            )

    for tk in notes.get("takeaways") or []:
        blob = " ".join(filter(None, [tk.get("text"), tk.get("translation")]))
        txt = (tk.get("translation") if q_is_zh and tk.get("translation") else tk.get("text")) or ""
        candidates.append(
            {
                "kind": "takeaway",
                "boost": 1.15,
                "time": "00:00:00",
                "start": 0.0,
                "speaker": "Takeaway",
                "snippet": txt,
                "blob": blob,
            }
        )

    scored: List[Tuple[float, Dict[str, Any]]] = []
    for c in candidates:
        c_tokens = _tokenize_bilingual(c["blob"])
        if not c_tokens:
            continue
        overlap = sum(1.0 for tok in q_set if tok in c_tokens)
        if q.lower() in c["blob"].lower():
            overlap += 3.0
        if overlap > 0:
            score = (overlap / (len(q_set) + 1.5)) * c["boost"]
            scored.append((score, c))

    scored.sort(key=lambda x: x[0], reverse=True)
    top_items = [item for _, item in scored[:top_k]]
    if not top_items:
        # Broad overview fallback (e.g. "summarize top takeaways")
        top_items = [c for c in candidates if c["kind"] in ("highlight", "qa", "takeaway")][:3]

    citations: List[Dict[str, Any]] = []
    seen_snip: set[str] = set()
    answer_lines: List[str] = []
    for item in top_items:
        snip = str(item.get("snippet") or "").strip()
        if not snip or snip[:80] in seen_snip:
            continue
        seen_snip.add(snip[:80])
        ts = str(item.get("time") or "00:00:00")
        start_val = round(float(item.get("start") or 0.0), 2)
        speaker = str(item.get("speaker") or "Speaker")
        citations.append(
            {
                "time": ts,
                "start": start_val,
                "speaker": speaker,
                "snippet": snip[:260],
            }
        )
        prefix = f"[{ts}] " if start_val > 0 else ""
        answer_lines.append(f"- {prefix}{snip}")

    if not answer_lines:
        msg = (
            "未在该期播客笔记中找到直接相关片段，建议尝试更换关键词。"
            if q_is_zh
            else "No directly matching passages were found in this episode's notes or transcript. Try rephrasing with a specific topic or speaker term."
        )
        return {"answer": msg, "citations": [], "mode": "grounded", "provider": None}

    ep_title = ((metadata.get("episode") or {}).get("title")) or metadata.get("episode_id") or "this episode"
    header = (
        f"基于本期节目《{ep_title}》的原文与结构化笔记，最相关的依据如下："
        if q_is_zh
        else f"Grounded answer from **{ep_title}**:"
    )
    return {
        "answer": header + "\n\n" + "\n".join(answer_lines),
        "citations": citations,
        "mode": "grounded",
        "provider": None,
    }


def ask_episode_via_backend(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    question: str,
    *,
    llm: str = "auto",
    fallback_transcript: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """Call `podcast_pipeline.synthesize.ask_episode` if available, else local grounded fallback."""
    try:
        from podcast_pipeline import synthesize as _synth_mod  # type: ignore

        if hasattr(_synth_mod, "ask_episode"):
            res = _synth_mod.ask_episode(
                metadata,
                notes,
                question,
                llm=llm,
                top_k=3,
                fallback_transcript=fallback_transcript,
            )
            if isinstance(res, dict) and "answer" in res:
                res.setdefault("citations", [])
                res.setdefault("mode", "grounded")
                res.setdefault("provider", None)
                return res
    except Exception:
        pass
    return _fallback_ask_episode(metadata, notes, question)


def ask_library_via_backend(
    episodes: List[Dict[str, Any]],
    question: str,
    *,
    llm: str = "auto",
    top_k: int = 8,
) -> Dict[str, Any]:
    """Call `podcast_pipeline.synthesize.ask_library` across all episodes."""
    try:
        from podcast_pipeline import synthesize as _synth_mod  # type: ignore

        if hasattr(_synth_mod, "ask_library"):
            res = _synth_mod.ask_library(
                episodes,
                question,
                llm=llm,
                top_k=top_k,
            )
            if isinstance(res, dict) and res.get("answer"):
                res.setdefault("citations", [])
                res.setdefault("mode", "grounded")
                res.setdefault("provider", None)
                res.setdefault("scope", "library")
                res.setdefault("episodes_searched", len(episodes))
                return res
    except Exception:
        pass
    if episodes:
        first = episodes[0]
        res = _fallback_ask_episode(first.get("metadata") or {}, first.get("notes") or {}, question)
        res["scope"] = "library"
        res["episodes_searched"] = len(episodes)
        return res
    return {
        "answer": "Your podcast library is currently empty. Add or process an episode first.",
        "citations": [],
        "mode": "grounded",
        "provider": None,
        "scope": "library",
        "episodes_searched": 0,
    }


def _feeds_file_path(episodes_dir: Path) -> Path:
    return episodes_dir / "feeds.json"


def _list_feeds_safe(episodes_dir: Path) -> List[Dict[str, Any]]:
    feeds_file = _feeds_file_path(episodes_dir)
    try:
        from podcast_pipeline import feeds as _feeds_mod  # type: ignore

        return list(_feeds_mod.list_feeds(feeds_file))
    except Exception:
        data = _read_json_if_exists(feeds_file) or {}
        raw = data.get("feeds")
        return list(raw) if isinstance(raw, list) else []


def _add_feed_safe(episodes_dir: Path, url: str, *, title: Optional[str] = None) -> Dict[str, Any]:
    feeds_file = _feeds_file_path(episodes_dir)
    episodes_dir.mkdir(parents=True, exist_ok=True)
    try:
        from podcast_pipeline import feeds as _feeds_mod  # type: ignore

        return dict(_feeds_mod.add_feed(url, feeds_file, title=title))
    except ImportError:
        data = _read_json_if_exists(feeds_file) or {"schema_version": "1.0", "feeds": [], "seen_guids": []}
        feeds_list = list(data.get("feeds") or [])
        for existing in feeds_list:
            if existing.get("url") == url:
                return existing
        entry = {
            "id": uuid.uuid4().hex[:12],
            "url": url,
            "title": title or url,
            "added_at_utc": _utc_now_iso(),
            "last_checked_utc": None,
            "last_episode_title": None,
        }
        feeds_list.append(entry)
        data["feeds"] = feeds_list
        feeds_file.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        return entry


def _import_opml_safe(episodes_dir: Path, opml_xml: str) -> Dict[str, Any]:
    feeds_file = _feeds_file_path(episodes_dir)
    episodes_dir.mkdir(parents=True, exist_ok=True)
    try:
        from podcast_pipeline import feeds as _feeds_mod  # type: ignore

        return dict(_feeds_mod.import_opml(opml_xml, feeds_file, is_xml_text=True))
    except ImportError:
        import xml.etree.ElementTree as ET

        root = ET.fromstring(opml_xml)
        added: List[Dict[str, Any]] = []
        skipped = 0
        existing_urls = {f.get("url") for f in _list_feeds_safe(episodes_dir)}
        for outline in root.iter("outline"):
            xml_url = (outline.attrib.get("xmlUrl") or outline.attrib.get("xmlurl") or "").strip()
            if not xml_url or not xml_url.startswith(("http://", "https://")):
                continue
            if xml_url in existing_urls:
                skipped += 1
                continue
            title = (outline.attrib.get("title") or outline.attrib.get("text") or xml_url).strip()
            added.append(_add_feed_safe(episodes_dir, xml_url, title=title))
            existing_urls.add(xml_url)
        return {"added": added, "skipped": skipped, "total": len(_list_feeds_safe(episodes_dir))}


def _remove_feed_safe(episodes_dir: Path, feed_id: str) -> bool:
    feeds_file = _feeds_file_path(episodes_dir)
    try:
        from podcast_pipeline import feeds as _feeds_mod  # type: ignore

        return bool(_feeds_mod.remove_feed(feed_id, feeds_file))
    except ImportError:
        data = _read_json_if_exists(feeds_file)
        if not data:
            return False
        feeds_list = list(data.get("feeds") or [])
        new_list = [f for f in feeds_list if f.get("id") != feed_id]
        if len(new_list) == len(feeds_list):
            return False
        data["feeds"] = new_list
        feeds_file.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        return True


# ---------------------------------------------------------------------------
# Episode Library Store & Full-Text Search
# ---------------------------------------------------------------------------


class EpisodeLibrary:
    """Reads disk episodes + optional built-in demo episodes safely."""

    def __init__(self, episodes_dir: Path | str, *, demo: bool = False) -> None:
        self.episodes_dir = Path(episodes_dir).expanduser().resolve()
        self.demo = demo
        self._demo_map = get_demo_episodes()

    def _disk_episode_ids(self) -> List[str]:
        if not self.episodes_dir.is_dir():
            return []
        ids: List[str] = []
        for entry in sorted(self.episodes_dir.iterdir(), key=lambda p: p.stat().st_mtime, reverse=True):
            if entry.is_dir() and not entry.name.startswith(".") and is_valid_episode_id(entry.name):
                if (
                    (entry / "metadata.json").is_file()
                    or (entry / "notes.json").is_file()
                    or (entry / "transcript_raw.json").is_file()
                ):
                    ids.append(entry.name)
        return ids

    def _should_include_demo(self, disk_ids: List[str]) -> bool:
        return self.demo or len(disk_ids) == 0

    def load_episode(self, episode_id: str) -> Optional[Dict[str, Any]]:
        if not is_valid_episode_id(episode_id):
            return None

        # Check demo episodes first when demo_id requested
        if episode_id in self._demo_map:
            meta, raw_notes = self._demo_map[episode_id]
            norm_notes = normalize_notes_for_ui(raw_notes, meta)
            return {
                "episode_id": episode_id,
                "is_demo": True,
                "status": "synthesized",
                "has_audio": True,
                "audio_path": None,
                "audio_url": f"/api/episodes/{episode_id}/audio",
                "metadata": meta,
                "notes": norm_notes,
                "raw_turns": [],
                "available_exports": [
                "obsidian",
                "notion",
                "markdown",
                "logseq",
                "tana",
                "anki",
                "readwise-csv",
                "srt",
                "vtt",
                "html",
                "json",
            ],
            }

        ep_dir = _resolve_episode_dir(self.episodes_dir, episode_id)
        if ep_dir is None:
            return None

        meta = _read_json_if_exists(ep_dir / "metadata.json") or {
            "episode_id": episode_id,
            "source_platform": "local",
            "podcast": {"title": "Local Podcast"},
            "episode": {"title": episode_id},
        }
        raw_notes = _read_json_if_exists(ep_dir / "notes.json")
        transcript_raw = _read_json_if_exists(ep_dir / "transcript_raw.json")
        raw_turns = _extract_raw_turns(transcript_raw)

        if raw_notes:
            status = "synthesized"
        elif transcript_raw:
            status = "transcribed"
        else:
            status = "ingested"

        norm_notes = normalize_notes_for_ui(raw_notes, meta, fallback_transcript=raw_turns)
        audio_file = _find_episode_audio_file(ep_dir, meta)
        has_audio = audio_file is not None

        # Ensure duration fallback from transcript_raw if metadata didn't capture it
        ep_info = meta.setdefault("episode", {})
        if not ep_info.get("duration_seconds") and transcript_raw and transcript_raw.get("duration_seconds"):
            dur_s = int(round(float(transcript_raw["duration_seconds"])))
            ep_info["duration_seconds"] = dur_s
            ep_info["duration_formatted"] = render_notion_md.format_hhmmss(dur_s)

        return {
            "episode_id": episode_id,
            "is_demo": False,
            "status": status,
            "has_audio": has_audio,
            "audio_path": audio_file,
            "audio_url": f"/api/episodes/{episode_id}/audio" if has_audio else None,
            "metadata": meta,
            "notes": norm_notes,
            "raw_turns": raw_turns,
            "available_exports": [
                "obsidian",
                "notion",
                "markdown",
                "logseq",
                "tana",
                "anki",
                "readwise-csv",
                "srt",
                "vtt",
                "html",
                "json",
            ],
        }

    def list_episodes(self) -> Tuple[List[Dict[str, Any]], bool]:
        disk_ids = self._disk_episode_ids()
        include_demo = self._should_include_demo(disk_ids)
        cards: List[Dict[str, Any]] = []

        if self.demo:
            # In explicit --demo mode, put flagship demo episodes first
            for demo_id in (DEMO_EPISODE_ID, DEMO_ZH_EPISODE_ID):
                ep = self.load_episode(demo_id)
                if ep:
                    cards.append(
                        _episode_summary_card(
                            demo_id,
                            ep["metadata"],
                            ep["notes"],
                            status=ep["status"],
                            has_audio=ep["has_audio"],
                            is_demo=True,
                        )
                    )

        for ep_id in disk_ids:
            ep = self.load_episode(ep_id)
            if ep:
                cards.append(
                    _episode_summary_card(
                        ep_id,
                        ep["metadata"],
                        ep["notes"],
                        status=ep["status"],
                        has_audio=ep["has_audio"],
                        is_demo=False,
                    )
                )

        if include_demo and not self.demo:
            for demo_id in (DEMO_EPISODE_ID, DEMO_ZH_EPISODE_ID):
                ep = self.load_episode(demo_id)
                if ep:
                    cards.append(
                        _episode_summary_card(
                            demo_id,
                            ep["metadata"],
                            ep["notes"],
                            status=ep["status"],
                            has_audio=ep["has_audio"],
                            is_demo=True,
                        )
                    )

        return cards, include_demo

    def search(self, query: str, *, limit: int = 40) -> List[Dict[str, Any]]:
        q = (query or "").strip()
        if not q:
            return []
        q_low = q.lower()
        cards, _ = self.list_episodes()
        hits: List[Dict[str, Any]] = []

        def _make_snippet(text: str) -> str:
            idx = text.lower().find(q_low)
            if idx < 0:
                return text[:180]
            start = max(0, idx - 60)
            end = min(len(text), idx + len(q) + 100)
            prefix = "…" if start > 0 else ""
            suffix = "…" if end < len(text) else ""
            return f"{prefix}{text[start:end].strip()}{suffix}"

        for card in cards:
            ep = self.load_episode(card["episode_id"])
            if not ep:
                continue
            ep_id = ep["episode_id"]
            ep_title = card["title"]
            pod_title = card["podcast_title"]
            notes = ep["notes"]

            def _add_hit(
                section: str,
                text: str,
                *,
                translation: Optional[str] = None,
                speaker: Optional[str] = None,
                time: Optional[str] = None,
                start: Optional[float] = None,
            ) -> None:
                if len(hits) >= limit:
                    return
                matched_text = text if q_low in (text or "").lower() else (translation or "")
                hits.append(
                    {
                        "episode_id": ep_id,
                        "episode_title": ep_title,
                        "podcast_title": pod_title,
                        "section": section,
                        "speaker": speaker,
                        "time": time,
                        "start": start,
                        "snippet": _make_snippet(matched_text),
                        "translation_snippet": _make_snippet(translation) if translation and q_low in translation.lower() else None,
                    }
                )

            if q_low in ep_title.lower() or q_low in pod_title.lower():
                _add_hit("title", f"{pod_title} — {ep_title}")

            # Summary
            s_obj = notes.get("summary") or {}
            if q_low in (s_obj.get("text") or "").lower() or q_low in (s_obj.get("translation") or "").lower():
                _add_hit("summary", s_obj.get("text") or "", translation=s_obj.get("translation"))

            # Takeaways
            for tk in notes.get("takeaways") or []:
                if q_low in (tk.get("text") or "").lower() or q_low in (tk.get("translation") or "").lower():
                    _add_hit("takeaways", tk.get("text") or "", translation=tk.get("translation"))

            # Q&As
            for qa in notes.get("qas") or []:
                blob = " ".join(
                    filter(None, [qa.get("question"), qa.get("answer"), qa.get("question_zh"), qa.get("answer_zh")])
                )
                if q_low in blob.lower():
                    _add_hit(
                        "qas",
                        f"{qa.get('question', '')} — {qa.get('answer', '')}",
                        translation=qa.get("answer_zh") or qa.get("question_zh"),
                        time=qa.get("timestamp"),
                        start=qa.get("start"),
                    )

            # Keywords
            for kw in notes.get("keywords") or []:
                blob = " ".join(
                    filter(None, [kw.get("term"), kw.get("description"), kw.get("term_zh"), kw.get("description_zh")])
                )
                if q_low in blob.lower():
                    _add_hit(
                        "keywords",
                        f"{kw.get('term', '')}: {kw.get('description', '')}",
                        translation=kw.get("description_zh") or kw.get("term_zh"),
                    )

            # Highlights
            for hl in notes.get("highlights") or []:
                if q_low in (hl.get("text") or "").lower() or q_low in (hl.get("translation") or "").lower():
                    _add_hit(
                        "highlights",
                        hl.get("text") or "",
                        translation=hl.get("translation"),
                        speaker=hl.get("speaker"),
                        time=hl.get("time"),
                        start=hl.get("start"),
                    )

            # Transcript turns
            for ch in notes.get("chapters") or []:
                for turn in ch.get("turns") or []:
                    if q_low in (turn.get("text") or "").lower() or q_low in (turn.get("translation") or "").lower():
                        _add_hit(
                            "transcript",
                            turn.get("text") or "",
                            translation=turn.get("translation"),
                            speaker=turn.get("speaker"),
                            time=turn.get("time"),
                            start=turn.get("start"),
                        )
                    if len(hits) >= limit:
                        break
                if len(hits) >= limit:
                    break
            if len(hits) >= limit:
                break

        return hits


# ---------------------------------------------------------------------------
# Background Pipeline Job Manager (POST /api/jobs)
# ---------------------------------------------------------------------------


class JobManager:
    """Thread-safe background job runner for ingest -> transcribe -> synthesize."""

    def __init__(self, episodes_dir: Path) -> None:
        self.episodes_dir = episodes_dir
        self._lock = threading.Lock()
        self._jobs: Dict[str, Dict[str, Any]] = {}

    def create_job(
        self,
        url: str,
        *,
        llm: str = "auto",
        backend: str = "senko",
        target_lang: Optional[str] = None,
        guid: Optional[str] = None,
        episode_index: int = 0,
    ) -> Dict[str, Any]:
        job_id = uuid.uuid4().hex[:12]
        job: Dict[str, Any] = {
            "job_id": job_id,
            "url": url,
            "llm": llm,
            "backend": backend,
            "target_lang": target_lang,
            "guid": guid,
            "episode_index": int(episode_index or 0),
            "status": "queued",
            "stage": "queued",
            "percent": 5,
            "episode_id": None,
            "error": None,
            "warning": None,
            "logs": [f"[{_utc_now_iso()[:19]}Z] Queued pipeline job for {url}"],
            "created_at": _utc_now_iso(),
            "updated_at": _utc_now_iso(),
        }
        with self._lock:
            self._jobs[job_id] = job
            # Keep memory bounded to last 50 jobs
            if len(self._jobs) > 50:
                oldest = next(iter(self._jobs))
                if oldest != job_id:
                    self._jobs.pop(oldest, None)

        t = threading.Thread(target=self._run_job, args=(job_id,), daemon=True)
        t.start()
        return dict(job)

    def _update(self, job_id: str, *, log: Optional[str] = None, **fields: Any) -> None:
        with self._lock:
            job = self._jobs.get(job_id)
            if not job:
                return
            job.update(fields)
            job["updated_at"] = _utc_now_iso()
            if log:
                job["logs"].append(f"[{_utc_now_iso()[:19]}Z] {log}")

    def get_job(self, job_id: str) -> Optional[Dict[str, Any]]:
        with self._lock:
            job = self._jobs.get(job_id)
            if not job:
                return None
            out = dict(job)
            out["logs"] = list(job["logs"])
            return out

    def list_jobs(self) -> List[Dict[str, Any]]:
        with self._lock:
            return [self.get_job(jid) for jid in reversed(list(self._jobs.keys())) if self._jobs.get(jid)]

    def _run_job(self, job_id: str) -> None:
        job = self.get_job(job_id)
        if not job:
            return
        url = job["url"]
        llm = job["llm"]
        backend = job["backend"]
        target_lang = job.get("target_lang")
        guid = job.get("guid")
        episode_index = int(job.get("episode_index") or 0)

        try:
            # Stage 1: Ingest
            self._update(job_id, status="running", stage="ingesting", percent=15, log="Stage 1/3: Ingesting episode metadata & audio...")
            from podcast_pipeline.ingest import ingest_episode

            self.episodes_dir.mkdir(parents=True, exist_ok=True)
            ingest_kwargs: Dict[str, Any] = {"output_root": self.episodes_dir}
            if guid:
                ingest_kwargs["guid"] = guid
            if episode_index:
                ingest_kwargs["episode_index"] = episode_index
            meta = ingest_episode(url, **ingest_kwargs)
            ep_id = meta.episode_id
            ep_dir = self.episodes_dir / ep_id
            self._update(
                job_id,
                episode_id=ep_id,
                percent=35,
                log=f"Ingested '{meta.episode.title}' (episode_id={ep_id}).",
            )

            # Stage 2: Local Diarization + MLX ASR
            self._update(
                job_id,
                stage="transcribing",
                percent=45,
                log=f"Stage 2/3: Running local diarization ({backend}) + MLX Qwen3-ASR...",
            )
            from podcast_pipeline.transcribe import run_transcription_pipeline

            tr_res = run_transcription_pipeline(
                ep_dir,
                output_dir=ep_dir,
                diarization_backend=backend,
                verbose=False,
            )
            turn_count = tr_res.get("turn_count", 0)
            self._update(
                job_id,
                percent=75,
                log=f"Transcription complete ({turn_count} speaker turns).",
            )

            # Stage 3: Optional Synthesis
            if llm and llm.lower() not in ("none", "skip", "off"):
                self._update(
                    job_id,
                    stage="synthesizing",
                    percent=82,
                    log=f"Stage 3/3: Synthesizing structured Podwise notes (llm={llm})...",
                )
                try:
                    from podcast_pipeline.synthesize import synthesize_episode  # type: ignore

                    synth_kwargs: Dict[str, Any] = {"llm": llm}
                    if target_lang:
                        synth_kwargs["target_lang"] = target_lang
                    synthesize_episode(ep_dir, **synth_kwargs)
                    self._update(job_id, percent=96, log="Podwise notes.json synthesized successfully.")
                except Exception as synth_exc:
                    self._update(
                        job_id,
                        warning=f"Transcript ready, but synthesis skipped: {synth_exc}",
                        log=f"Synthesis skipped ({synth_exc}). Interactive transcript is ready to read.",
                    )

            self._update(
                job_id,
                status="done",
                stage="done",
                percent=100,
                log="Pipeline finished! Ready to open in Local Podwise.",
            )
        except Exception as exc:
            self._update(
                job_id,
                status="error",
                stage="error",
                error=str(exc),
                log=f"Pipeline failed: {exc}",
            )


# ---------------------------------------------------------------------------
# HTTP Range Helper & Request Handler
# ---------------------------------------------------------------------------


def parse_byte_range(range_header: str, total_size: int) -> Optional[Tuple[int, int]]:
    """Parse single HTTP `Range: bytes=start-end` header. Returns `(start, end)` inclusive or None."""
    if not range_header or total_size <= 0:
        return None
    m = re.match(r"^bytes=(\d*)-(\d*)$", range_header.strip())
    if not m:
        return None
    start_s, end_s = m.group(1), m.group(2)
    if not start_s and not end_s:
        return None
    if start_s and not end_s:
        start = int(start_s)
        end = total_size - 1
    elif not start_s and end_s:
        suffix = int(end_s)
        if suffix <= 0:
            return None
        start = max(0, total_size - suffix)
        end = total_size - 1
    else:
        start = int(start_s)
        end = min(int(end_s), total_size - 1)
    if start < 0 or start >= total_size or end < start:
        return None
    return start, end


class PodwiseHTTPServer(ThreadingHTTPServer):
    """ThreadingHTTPServer carrying episode library & job manager state."""

    allow_reuse_address = True
    daemon_threads = True

    def __init__(
        self,
        server_address: Tuple[str, int],
        library: EpisodeLibrary,
        jobs: JobManager,
        *,
        quiet: bool = False,
        api_token: Optional[str] = None,
    ) -> None:
        self.library = library
        self.jobs = jobs
        self.quiet = quiet
        raw_tok = api_token if api_token is not None else os.environ.get("PODLOCAL_API_TOKEN", "")
        self.api_token: str = str(raw_tok or "").strip()
        super().__init__(server_address, PodwiseRequestHandler)


class PodwiseRequestHandler(BaseHTTPRequestHandler):
    """REST API + SPA static handler for Local Podwise."""

    protocol_version = "HTTP/1.1"
    server: PodwiseHTTPServer  # type: ignore[assignment]

    def log_message(self, format: str, *args: Any) -> None:
        if not getattr(self.server, "quiet", False):
            super().log_message(format, *args)

    def _send_security_headers(self) -> None:
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "SAMEORIGIN")
        self.send_header("Referrer-Policy", "no-referrer")

    def _check_auth(self, *, head_only: bool = False) -> bool:
        expected = getattr(self.server, "api_token", "")
        if not expected:
            return True
        expected_bytes = expected.encode("utf-8")
        auth_hdr = (self.headers.get("Authorization") or "").strip()
        if auth_hdr.lower().startswith("bearer "):
            cand = auth_hdr[7:].strip().encode("utf-8")
            if hmac.compare_digest(cand, expected_bytes):
                return True
        elif auth_hdr.lower().startswith("basic "):
            try:
                decoded = base64.b64decode(auth_hdr[6:].strip()).decode("utf-8", errors="strict")
                if ":" in decoded:
                    _, pw = decoded.split(":", 1)
                    if hmac.compare_digest(pw.encode("utf-8"), expected_bytes):
                        return True
            except Exception:
                pass

        path_only = urlsplit(self.path).path
        accept = (self.headers.get("Accept") or "").lower()
        is_browser_nav = (not path_only.startswith("/api/")) or (
            "text/html" in accept and "application/json" not in accept
        )
        challenge = 'Basic realm="PodLocal"' if is_browser_nav else 'Bearer realm="PodLocal"'
        payload = json.dumps(
            {"error": "Unauthorized: valid Bearer token required"}, ensure_ascii=False
        ).encode("utf-8")
        self.send_response(HTTPStatus.UNAUTHORIZED)
        self._send_security_headers()
        self.send_header("WWW-Authenticate", challenge)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if not head_only:
            self.wfile.write(payload)
        return False

    def _send_json(self, status: int, payload: Any) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self._send_security_headers()
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _send_bytes(
        self,
        status: int,
        data: bytes,
        content_type: str,
        *,
        extra_headers: Optional[Dict[str, str]] = None,
        head_only: bool = False,
    ) -> None:
        self.send_response(status)
        self._send_security_headers()
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        if not head_only:
            self.wfile.write(data)

    def _serve_static(self, rel_path: str, *, head_only: bool = False) -> None:
        clean_rel = unquote(rel_path).lstrip("/")
        if not clean_rel or ".." in clean_rel or "\\" in clean_rel:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid static path"})
            return
        root = STATIC_DIR.resolve()
        target = (root / clean_rel).resolve()
        if not target.is_relative_to(root) or not target.is_file():
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Static asset not found"})
            return
        mime = STATIC_MIME_TYPES.get(target.suffix.lower()) or mimetypes.guess_type(str(target))[0] or "application/octet-stream"
        data = target.read_bytes()
        self._send_bytes(
            HTTPStatus.OK,
            data,
            mime,
            extra_headers={"Cache-Control": "no-cache"},
            head_only=head_only,
        )

    def _serve_audio_stream(self, ep_id: str, *, head_only: bool = False) -> None:
        ep = self.server.library.load_episode(ep_id)
        if ep is None:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Episode not found"})
            return

        range_header = self.headers.get("Range")

        if ep["is_demo"]:
            data = get_demo_audio_bytes(ep_id)
            total = len(data)
            content_type = "audio/wav"
            if range_header:
                parsed = parse_byte_range(range_header, total)
                if parsed is None:
                    self._send_bytes(
                        HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE,
                        b"",
                        "text/plain",
                        extra_headers={"Content-Range": f"bytes */{total}", "Accept-Ranges": "bytes"},
                        head_only=head_only,
                    )
                    return
                start, end = parsed
                chunk = data[start : end + 1]
                self._send_bytes(
                    HTTPStatus.PARTIAL_CONTENT,
                    chunk,
                    content_type,
                    extra_headers={
                        "Accept-Ranges": "bytes",
                        "Content-Range": f"bytes {start}-{end}/{total}",
                        "Cache-Control": "private, max-age=3600",
                    },
                    head_only=head_only,
                )
                return
            self._send_bytes(
                HTTPStatus.OK,
                data,
                content_type,
                extra_headers={
                    "Accept-Ranges": "bytes",
                    "Cache-Control": "private, max-age=3600",
                },
                head_only=head_only,
            )
            return

        audio_path: Optional[Path] = ep.get("audio_path")
        if audio_path is None or not audio_path.is_file():
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Audio file not available for this episode"})
            return

        total = audio_path.stat().st_size
        content_type = (
            AUDIO_MIME_TYPES.get(audio_path.suffix.lower())
            or mimetypes.guess_type(str(audio_path))[0]
            or "application/octet-stream"
        )

        start, end = 0, total - 1
        status = HTTPStatus.OK
        extra_headers = {"Accept-Ranges": "bytes", "Cache-Control": "private, max-age=3600"}
        if range_header:
            parsed = parse_byte_range(range_header, total)
            if parsed is None:
                self._send_bytes(
                    HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE,
                    b"",
                    "text/plain",
                    extra_headers={"Content-Range": f"bytes */{total}", "Accept-Ranges": "bytes"},
                    head_only=head_only,
                )
                return
            start, end = parsed
            status = HTTPStatus.PARTIAL_CONTENT
            extra_headers["Content-Range"] = f"bytes {start}-{end}/{total}"

        length = max(0, end - start + 1)
        self.send_response(status)
        self._send_security_headers()
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(length))
        for k, v in extra_headers.items():
            self.send_header(k, v)
        self.end_headers()
        if head_only or length == 0:
            return

        try:
            with audio_path.open("rb") as fh:
                fh.seek(start)
                remaining = length
                while remaining > 0:
                    buf = fh.read(min(STREAM_CHUNK_SIZE, remaining))
                    if not buf:
                        break
                    self.wfile.write(buf)
                    remaining -= len(buf)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _handle_get_or_head(self, *, head_only: bool = False) -> None:
        if not self._check_auth(head_only=head_only):
            return
        parsed = urlsplit(self.path)
        raw_path = parsed.path
        decoded_path = unquote(raw_path)
        query = parse_qs(parsed.query)

        # Reject path traversal sequences anywhere in API paths immediately
        if decoded_path.startswith("/api/") and (".." in raw_path or ".." in decoded_path or "\\" in decoded_path):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid path"})
            return

        if decoded_path in ("/", "/index.html"):
            self._serve_static("index.html", head_only=head_only)
            return

        if decoded_path.startswith("/static/"):
            self._serve_static(decoded_path[len("/static/") :], head_only=head_only)
            return

        if decoded_path == "/api/health":
            self._send_json(
                HTTPStatus.OK,
                {
                    "status": "ok",
                    "demo": self.server.library.demo,
                    "episodes_dir": str(self.server.library.episodes_dir),
                },
            )
            return

        if decoded_path == "/api/doctor":
            from podcast_pipeline.cli import collect_doctor_report

            raw_report = collect_doctor_report(self.server.library.episodes_dir)
            safe_lib = {
                k: v
                for k, v in (raw_report.get("episodes_library") or {}).items()
                if k != "episodes_dir"
            }
            payload = dict(raw_report)
            payload["episodes_library"] = safe_lib
            payload["demo_mode"] = self.server.library.demo
            payload["auth_enabled"] = bool(self.server.api_token)
            self._send_json(HTTPStatus.OK, payload)
            return

        if decoded_path == "/api/episodes":
            episodes, demo_active = self.server.library.list_episodes()
            self._send_json(
                HTTPStatus.OK,
                {
                    "episodes": episodes,
                    "demo_mode": demo_active,
                    "total": len(episodes),
                },
            )
            return

        if decoded_path == "/api/search":
            q = (query.get("q") or [""])[0]
            results = self.server.library.search(q)
            self._send_json(
                HTTPStatus.OK,
                {"query": q, "total_hits": len(results), "results": results},
            )
            return

        if decoded_path == "/api/jobs":
            self._send_json(HTTPStatus.OK, {"jobs": self.server.jobs.list_jobs()})
            return

        if decoded_path == "/api/feeds":
            feeds_list = _list_feeds_safe(self.server.library.episodes_dir)
            self._send_json(HTTPStatus.OK, {"feeds": feeds_list, "total": len(feeds_list)})
            return

        if decoded_path == "/api/settings":
            from podcast_pipeline import config_store

            self._send_json(HTTPStatus.OK, config_store.get_public_config())
            return

        if decoded_path == "/api/podcasts/search":
            q = (query.get("q") or [""])[0].strip()
            if not q:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing required query parameter 'q'"})
                return
            country = (query.get("country") or ["us"])[0].strip().lower() or "us"
            if not re.match(r"^[a-z]{2}$", country):
                country = "us"
            try:
                limit = max(1, min(25, int((query.get("limit") or ["12"])[0])))
            except ValueError:
                limit = 12
            from podcast_pipeline import feeds as _feeds_mod

            try:
                results = _feeds_mod.search_podcasts(q, country=country, limit=limit)
            except _feeds_mod.FeedError as exc:
                self._send_json(HTTPStatus.BAD_GATEWAY, {"error": str(exc)})
                return
            self._send_json(
                HTTPStatus.OK,
                {"query": q, "country": country, "total": len(results), "results": results},
            )
            return

        if decoded_path == "/api/podcasts/episodes":
            feed_url = (query.get("feed_url") or [""])[0].strip()
            if not feed_url:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing required query parameter 'feed_url'"})
                return
            try:
                limit = max(1, min(30, int((query.get("limit") or ["15"])[0])))
            except ValueError:
                limit = 15
            from podcast_pipeline import feeds as _feeds_mod

            try:
                _feeds_mod.validate_public_feed_url(feed_url)
            except (ValueError, _feeds_mod.FeedError) as exc:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
                return
            try:
                preview = _feeds_mod.preview_feed_episodes(feed_url, limit=limit)
            except _feeds_mod.FeedError as exc:
                self._send_json(HTTPStatus.BAD_GATEWAY, {"error": str(exc)})
                return
            self._send_json(HTTPStatus.OK, preview)
            return

        if decoded_path.startswith("/api/jobs/"):
            job_id = decoded_path[len("/api/jobs/") :].strip("/")
            job = self.server.jobs.get_job(job_id)
            if not job:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Job not found"})
                return
            self._send_json(HTTPStatus.OK, job)
            return

        if decoded_path.startswith("/api/episodes/"):
            tail = decoded_path[len("/api/episodes/") :]
            parts = [p for p in tail.split("/") if p != ""]
            if not parts:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing episode ID"})
                return
            ep_id = parts[0]
            if not is_valid_episode_id(ep_id):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid episode ID"})
                return

            # GET /api/episodes/<id>
            if len(parts) == 1:
                ep = self.server.library.load_episode(ep_id)
                if ep is None:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Episode not found"})
                    return
                payload = {
                    "episode_id": ep["episode_id"],
                    "is_demo": ep["is_demo"],
                    "status": ep["status"],
                    "has_audio": ep["has_audio"],
                    "audio_url": ep["audio_url"],
                    "metadata": ep["metadata"],
                    "notes": ep["notes"],
                    "available_exports": ep["available_exports"],
                }
                self._send_json(HTTPStatus.OK, payload)
                return

            # GET /api/episodes/<id>/audio
            if len(parts) == 2 and parts[1] == "audio":
                self._serve_audio_stream(ep_id, head_only=head_only)
                return

            # GET /api/episodes/<id>/export/<fmt>
            if len(parts) == 3 and parts[1] == "export":
                fmt = parts[2]
                ep = self.server.library.load_episode(ep_id)
                if ep is None:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Episode not found"})
                    return
                ep_title = (ep["metadata"].get("episode") or {}).get("title") or ep_id
                slug = _safe_filename_slug(ep_title, fallback=ep_id)
                split_flag = (query.get("split") or ["0"])[0].lower() in ("1", "true")
                if fmt.lower().strip() == "obsidian" and split_flag:
                    import tempfile
                    from podcast_pipeline import exporters as _exp_mod

                    raw_sub = (query.get("transcript_dir") or ["Transcripts"])[0]
                    clean_sub = re.sub(r"[^A-Za-z0-9_.-]+", "-", str(raw_sub or "").strip()).strip("-.") or "Transcripts"
                    with tempfile.TemporaryDirectory() as td:
                        td_path = Path(td)
                        note_dest = td_path / f"{slug}.md"
                        note_md = _exp_mod.export_obsidian(
                            ep["metadata"],
                            ep["notes"],
                            out_path=note_dest,
                            fallback_transcript=ep.get("raw_turns"),
                            split_transcript=True,
                            transcript_subdir=clean_sub,
                        )
                        tr_file = td_path / clean_sub / f"{slug}-transcript.md"
                        tr_md = tr_file.read_text(encoding="utf-8") if tr_file.is_file() else None
                    self._send_json(
                        HTTPStatus.OK,
                        {
                            "episode_id": ep_id,
                            "slug": slug,
                            "note_filename": f"{slug}.md",
                            "note_markdown": note_md,
                            "transcript_subdir": clean_sub,
                            "transcript_filename": f"{slug}-transcript.md" if tr_md else None,
                            "transcript_markdown": tr_md,
                        },
                    )
                    return
                try:
                    data, content_type, ext = export_episode_content(
                        fmt, ep["metadata"], ep["notes"], fallback_transcript=ep.get("raw_turns")
                    )
                except ValueError as exc:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
                    return
                inline = (query.get("inline") or ["0"])[0] in ("1", "true")
                headers: Dict[str, str] = {"Cache-Control": "no-store"}
                if not inline:
                    headers["Content-Disposition"] = f'attachment; filename="{slug}-{fmt}.{ext}"'
                self._send_bytes(HTTPStatus.OK, data, content_type, extra_headers=headers, head_only=head_only)
                return

        self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found"})

    def do_GET(self) -> None:
        try:
            self._handle_get_or_head(head_only=False)
        except Exception as exc:  # pragma: no cover
            if not getattr(self.server, "quiet", False):
                traceback.print_exc()
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})

    def do_HEAD(self) -> None:
        try:
            self._handle_get_or_head(head_only=True)
        except Exception as exc:  # pragma: no cover
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": str(exc)})

    def _read_json_body(self) -> Optional[Dict[str, Any]]:
        try:
            content_len = int(self.headers.get("Content-Length") or "0")
        except ValueError:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid Content-Length"})
            return None
        if content_len <= 0 or content_len > MAX_JSON_BODY_BYTES:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Request body missing or too large"})
            return None
        try:
            raw_body = self.rfile.read(content_len)
            body = json.loads(raw_body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid JSON body"})
            return None
        if not isinstance(body, dict):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Expected JSON object"})
            return None
        return body

    def do_POST(self) -> None:
        if not self._check_auth():
            return
        parsed = urlsplit(self.path)
        raw_path = parsed.path
        decoded_path = unquote(raw_path)

        if decoded_path.startswith("/api/") and (".." in raw_path or ".." in decoded_path or "\\" in decoded_path):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid path"})
            return

        # POST /api/settings (save masked AI provider & target language config)
        if decoded_path == "/api/settings":
            body = self._read_json_body()
            if body is None:
                return
            from podcast_pipeline import config_store

            try:
                updated = config_store.save_config(body)
            except ValueError as exc:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
                return
            self._send_json(HTTPStatus.OK, updated)
            return

        # POST /api/settings/test (probe LLM provider connectivity)
        if decoded_path == "/api/settings/test":
            body = self._read_json_body()
            if body is None:
                return
            provider = str(body.get("provider") or "").strip().lower()
            if not provider:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing required 'provider' field"})
                return
            model = str(body.get("model") or "").strip()
            api_key_raw = body.get("api_key")
            api_key = str(api_key_raw).strip() if isinstance(api_key_raw, str) and api_key_raw.strip() else None
            base_url = str(body.get("base_url") or "").strip()
            from podcast_pipeline import config_store

            result = config_store.test_llm_connection(
                provider, model=model, api_key=api_key, base_url=base_url
            )
            self._send_json(HTTPStatus.OK, result)
            return

        # POST /api/ask (cross-episode Ask Your Library)
        if decoded_path == "/api/ask":
            body = self._read_json_body()
            if body is None:
                return
            question = str(body.get("question") or "").strip()
            if not question:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing required 'question' field"})
                return
            if len(question) > 2000:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Question too long (max 2000 chars)"})
                return
            llm = str(body.get("llm") or "auto").strip()
            try:
                top_k = max(1, min(16, int(body.get("top_k") or 8)))
            except (TypeError, ValueError):
                top_k = 8
            cards, _ = self.server.library.list_episodes()
            loaded_eps: List[Dict[str, Any]] = []
            for card in cards:
                ep_data = self.server.library.load_episode(card["episode_id"])
                if ep_data is not None:
                    loaded_eps.append(ep_data)
            result = ask_library_via_backend(loaded_eps, question, llm=llm, top_k=top_k)
            self._send_json(HTTPStatus.OK, result)
            return

        # POST /api/episodes/<id>/ask
        if decoded_path.startswith("/api/episodes/"):
            tail = decoded_path[len("/api/episodes/") :]
            parts = [p for p in tail.split("/") if p != ""]
            if len(parts) == 2 and parts[1] == "ask":
                ep_id = parts[0]
                if not is_valid_episode_id(ep_id):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid episode ID"})
                    return
                ep = self.server.library.load_episode(ep_id)
                if ep is None:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Episode not found"})
                    return
                body = self._read_json_body()
                if body is None:
                    return
                question = str(body.get("question") or "").strip()
                if not question:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing required 'question' field"})
                    return
                if len(question) > 2000:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Question too long (max 2000 chars)"})
                    return
                llm = str(body.get("llm") or "auto").strip()
                result = ask_episode_via_backend(
                    ep["metadata"],
                    ep["notes"],
                    question,
                    llm=llm,
                    fallback_transcript=ep.get("raw_turns"),
                )
                self._send_json(HTTPStatus.OK, result)
                return

        # POST /api/feeds (add single RSS URL or import OPML XML)
        if decoded_path == "/api/feeds":
            body = self._read_json_body()
            if body is None:
                return
            opml_xml = str(body.get("opml") or "").strip()
            if opml_xml:
                try:
                    summary = _import_opml_safe(self.server.library.episodes_dir, opml_xml)
                except Exception as exc:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": f"Invalid OPML XML: {exc}"})
                    return
                feeds_list = _list_feeds_safe(self.server.library.episodes_dir)
                self._send_json(HTTPStatus.CREATED, {**summary, "feeds": feeds_list})
                return

            url = str(body.get("url") or "").strip()
            if not url or not url.startswith(("http://", "https://")):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Provide a valid http(s) RSS 'url' or 'opml' XML"})
                return
            title = str(body.get("title") or "").strip() or None
            try:
                entry = _add_feed_safe(self.server.library.episodes_dir, url, title=title)
            except Exception as exc:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(exc)})
                return
            feeds_list = _list_feeds_safe(self.server.library.episodes_dir)
            self._send_json(HTTPStatus.CREATED, {"feed": entry, "feeds": feeds_list})
            return

        # POST /api/jobs
        if decoded_path != "/api/jobs":
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found"})
            return

        body = self._read_json_body()
        if body is None:
            return

        url = str(body.get("url") or "").strip()
        if not url:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Missing required 'url' field"})
            return
        if url.lower().startswith(("javascript:", "data:")):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Unsupported URL scheme"})
            return

        backend = str(body.get("backend") or "senko").strip().lower()
        if backend not in ("senko", "sortformer", "sherpa-onnx", "auto"):
            self._send_json(
                HTTPStatus.BAD_REQUEST,
                {"error": "Backend must be 'senko', 'sortformer', 'sherpa-onnx', or 'auto'"},
            )
            return

        llm = str(body.get("llm") or "auto").strip()
        target_lang = str(body.get("target_lang") or "").strip() or None
        guid = str(body.get("guid") or "").strip() or None
        try:
            episode_index = max(0, int(body.get("episode_index") or 0))
        except (TypeError, ValueError):
            episode_index = 0
        job = self.server.jobs.create_job(
            url,
            llm=llm,
            backend=backend,
            target_lang=target_lang,
            guid=guid,
            episode_index=episode_index,
        )
        self._send_json(HTTPStatus.ACCEPTED, job)

    def do_DELETE(self) -> None:
        if not self._check_auth():
            return
        parsed = urlsplit(self.path)
        raw_path = parsed.path
        decoded_path = unquote(raw_path)

        if decoded_path.startswith("/api/") and (".." in raw_path or ".." in decoded_path or "\\" in decoded_path):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid path"})
            return

        if decoded_path.startswith("/api/feeds/"):
            feed_id = decoded_path[len("/api/feeds/") :].strip("/")
            if not is_valid_episode_id(feed_id):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid feed ID"})
                return
            removed = _remove_feed_safe(self.server.library.episodes_dir, feed_id)
            if not removed:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Feed not found"})
                return
            feeds_list = _list_feeds_safe(self.server.library.episodes_dir)
            self._send_json(HTTPStatus.OK, {"removed": feed_id, "feeds": feeds_list})
            return

        self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found"})


def create_server(
    episodes_dir: Path | str = "episodes",
    host: str = "127.0.0.1",
    port: int = 8765,
    demo: bool = False,
    *,
    quiet: bool = False,
    api_token: Optional[str] = None,
) -> PodwiseHTTPServer:
    """Create a configured `PodwiseHTTPServer` without blocking (ideal for tests & CLI)."""
    ep_dir = Path(episodes_dir).expanduser().resolve()
    library = EpisodeLibrary(ep_dir, demo=demo)
    jobs = JobManager(ep_dir)
    return PodwiseHTTPServer((host, int(port)), library, jobs, quiet=quiet, api_token=api_token)


def serve(
    episodes_dir: Path | str = "episodes",
    host: str = "127.0.0.1",
    port: int = 8765,
    demo: bool = False,
    open_browser: bool = True,
    *,
    api_token: Optional[str] = None,
) -> None:
    """Run the Local Podwise web server until interrupted (Ctrl+C)."""
    server = create_server(episodes_dir=episodes_dir, host=host, port=port, demo=demo, api_token=api_token)
    actual_host, actual_port = server.server_address[:2]
    url = f"http://{actual_host}:{actual_port}/"
    mode_tag = " [DEMO MODE]" if demo else ""
    print(f"PodLocal Web UI{mode_tag} listening at {url}")
    print(f"Episodes directory: {server.library.episodes_dir}")
    if server.api_token:
        print("Bearer authentication: enabled")
    print("Press Ctrl+C to stop.")

    if open_browser:
        threading.Timer(0.35, lambda: webbrowser.open(url)).start()

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down PodLocal server...")
    finally:
        server.server_close()


def export_static_demo(out_dir: Path | str) -> Path:
    """Export a 100% static, zero-backend GitHub Pages interactive demo bundle.

    Generates:
    - `index.html`, `styles.css`, `app.js` (relative asset paths + `PODLOCAL_STATIC_MODE = true`)
    - `data/episodes.json` & `data/episodes/<id>.json`
    - `data/audio/<id>.wav` (synthesized gentle chime audio)
    - `data/exports/<id>-<fmt>.<ext>` (Obsidian, Notion, SRT, VTT, HTML, JSON)
    """
    target = Path(out_dir).expanduser().resolve()
    target.mkdir(parents=True, exist_ok=True)
    data_dir = target / "data"
    ep_data_dir = data_dir / "episodes"
    audio_dir = data_dir / "audio"
    exports_dir = data_dir / "exports"
    for d in (data_dir, ep_data_dir, audio_dir, exports_dir):
        d.mkdir(parents=True, exist_ok=True)

    # Use an isolated demo-only EpisodeLibrary (no local user episodes leaked!)
    lib = EpisodeLibrary(target / "__empty_episodes__", demo=True)
    cards, _ = lib.list_episodes()

    (data_dir / "episodes.json").write_text(
        json.dumps({"episodes": cards, "demo_mode": True, "total": len(cards)}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    for card in cards:
        ep_id = card["episode_id"]
        ep = lib.load_episode(ep_id)
        if not ep:
            continue

        # Write synthesized audio WAV
        wav_bytes = get_demo_audio_bytes(ep_id)
        (audio_dir / f"{ep_id}.wav").write_bytes(wav_bytes)

        # Write all export formats so 1-click downloads work with zero backend
        export_links: Dict[str, str] = {}
        for fmt in (
            "obsidian",
            "notion",
            "markdown",
            "logseq",
            "tana",
            "anki",
            "readwise-csv",
            "srt",
            "vtt",
            "html",
            "json",
        ):
            content_bytes, _, ext = export_episode_content(fmt, ep["metadata"], ep["notes"])
            fname = f"{ep_id}-{fmt}.{ext}"
            (exports_dir / fname).write_bytes(content_bytes)
            export_links[fmt] = f"./data/exports/{fname}"

        ep_payload = {
            "episode_id": ep["episode_id"],
            "is_demo": True,
            "status": ep["status"],
            "has_audio": True,
            "audio_url": f"./data/audio/{ep_id}.wav",
            "metadata": ep["metadata"],
            "notes": ep["notes"],
            "available_exports": ep["available_exports"],
            "static_exports": export_links,
        }
        (ep_data_dir / f"{ep_id}.json").write_text(
            json.dumps(ep_payload, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

    # Export AI provider presets & supported target languages (zero secrets!) for Static Demo Settings modal
    try:
        from podcast_pipeline import config_store

        static_settings = {
            "schema_version": "1.0",
            "llm": {
                "provider": "ollama",
                "model": "qwen3:8b",
                "base_url": "http://localhost:11434/v1",
                "has_api_key": False,
                "api_key_masked": "",
            },
            "providers_status": {},
            "target_language": "zh",
            "presets": config_store.PROVIDER_PRESETS,
            "target_languages": config_store.SUPPORTED_TARGET_LANGUAGES,
        }
        (data_dir / "settings_presets.json").write_text(
            json.dumps(static_settings, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
    except Exception:
        pass

    # Copy & adapt static SPA assets + PWA manifest/icon to relative paths for GitHub Pages
    index_src = (STATIC_DIR / "index.html").read_text(encoding="utf-8")
    index_static = index_src.replace('href="/static/styles.css"', 'href="./styles.css"')
    index_static = index_static.replace('href="/static/manifest.json"', 'href="./manifest.json"')
    index_static = index_static.replace('href="/static/icon.svg"', 'href="./icon.svg"')
    index_static = index_static.replace(
        '<script src="/static/app.js" defer></script>',
        '<script>window.PODLOCAL_STATIC_MODE = true;</script>\n  <script src="./app.js" defer></script>',
    )
    (target / "index.html").write_text(index_static, encoding="utf-8")
    (target / "styles.css").write_text((STATIC_DIR / "styles.css").read_text(encoding="utf-8"), encoding="utf-8")
    (target / "app.js").write_text((STATIC_DIR / "app.js").read_text(encoding="utf-8"), encoding="utf-8")
    for pwa_asset in ("manifest.json", "icon.svg"):
        src_asset = STATIC_DIR / pwa_asset
        if src_asset.is_file():
            (target / pwa_asset).write_bytes(src_asset.read_bytes())
    # Prevent Jekyll from ignoring files if served via GitHub Pages
    (target / ".nojekyll").write_text("", encoding="utf-8")
    return target
