#!/usr/bin/env python3
"""Render Podwise-style podcast notes into exact Notion-flavored Markdown + MCP chunks.

Stdlib-only (Python 3.9+ compatible, zero external dependencies).
Matches the Podwise Notion database schema and Notion-flavored Markdown format
documented in `docs/podwise-notion-spec.md`.

Usage:
    python3 src/podcast_pipeline/render_notion_md.py \\
        --metadata episodes/<id>/metadata.json \\
        --notes episodes/<id>/notes.json \\
        --out-dir episodes/<id>

    # Run built-in self-tests (zh, en_bilingual, escaping, chunking, payload):
    python3 src/podcast_pipeline/render_notion_md.py --self-test
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple, Union
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

DEFAULT_CONFIG_PATH = Path(__file__).resolve().parents[2] / "config" / "notion.json"
DEFAULT_MAX_CHUNK_CHARS = 9_000

DEFAULT_NOTION_CONFIG: Dict[str, Any] = {
    "database_name": "Podcast Library",
    "database_id": "YOUR_NOTION_DATABASE_ID",
    "data_source_id": "YOUR_NOTION_DATA_SOURCE_ID",
    "data_source_url": "collection://YOUR_NOTION_DATA_SOURCE_ID",
    "chunking": {"max_chunk_chars": DEFAULT_MAX_CHUNK_CHARS},
}

_UNESCAPED_DOLLAR_RE = re.compile(r"(?<!\\)\$")
_UNESCAPED_LT_RE = re.compile(r"(?<!\\)<")
_Q_PREFIX_RE = re.compile(r"^\s*Q\s*[:：]\s*", re.IGNORECASE)
_A_PREFIX_RE = re.compile(r"^\s*A\s*[:：]\s*", re.IGNORECASE)


# ---------------------------------------------------------------------------
# Escaping & formatting helpers
# ---------------------------------------------------------------------------


def escape_notion_text(text: str, *, allow_newlines: bool = False) -> str:
    """Escape literal `$` and `<` for Notion-flavored Markdown.

    - `$` -> `\\$` (prevents KaTeX inline/display math parsing)
    - `<` -> `\\<` (prevents accidental Notion XML tag parsing)
    - Normalizes CRLF to LF.
    - When `allow_newlines=False` (default for XML-wrapped single blocks like
      `<p>`, `<li>`, `<quote>`, `<h3>`, `<callout>`, `<td>`), collapses internal
      newlines into `<br />` so blank lines never touch XML tags.
    """
    if not text:
        return ""
    s = str(text).replace("\r\n", "\n").replace("\r", "\n").strip()
    s = _UNESCAPED_DOLLAR_RE.sub(r"\\$", s)
    s = _UNESCAPED_LT_RE.sub(r"\\<", s)
    if not allow_newlines:
        lines = [ln.strip() for ln in s.split("\n") if ln.strip()]
        s = "<br />".join(lines)
    return s


def escape_url_attr(url: str) -> str:
    """Safely escape double quotes inside an XML attribute value."""
    return str(url).strip().replace('"', "&quot;")


def canonicalize_link(url: str) -> str:
    """Strip Xiaoyuzhou share tracking query param `?s=...` if present."""
    if not url:
        return ""
    parts = urlsplit(url.strip())
    if "xiaoyuzhoufm.com" in parts.netloc.lower() and parts.query:
        filtered = [(k, v) for k, v in parse_qsl(parts.query, keep_blank_values=True) if k != "s"]
        return urlunsplit((parts.scheme, parts.netloc, parts.path, urlencode(filtered), parts.fragment))
    return url.strip()


def format_hhmmss(value: Any) -> str:
    """Normalize seconds (int/float) or 'MM:SS' / 'HH:MM:SS' string to 'HH:MM:SS'."""
    if value is None or value == "":
        return "00:00:00"
    if isinstance(value, (int, float)):
        total = max(0, int(round(value)))
        h, rem = divmod(total, 3600)
        m, s = divmod(rem, 60)
        return f"{h:02d}:{m:02d}:{s:02d}"
    raw = str(value).strip().strip("()")
    if not raw:
        return "00:00:00"
    # Pure numeric string
    try:
        return format_hhmmss(float(raw))
    except ValueError:
        pass
    parts = raw.split(":")
    try:
        nums = [int(float(p)) for p in parts]
    except ValueError:
        return raw
    if len(nums) == 2:
        m, s = nums
        h, m = divmod(m, 60)
        return f"{h:02d}:{m:02d}:{s:02d}"
    if len(nums) == 3:
        h, m, s = nums
        return f"{h:02d}:{m:02d}:{s:02d}"
    return raw


def parse_seconds(value: Any) -> Optional[float]:
    """Convert timestamp ('MM:SS', 'HH:MM:SS', or number) to float seconds."""
    if value is None or value == "":
        return None
    if isinstance(value, (int, float)):
        return float(value)
    raw = str(value).strip().strip("()")
    try:
        return float(raw)
    except ValueError:
        pass
    parts = raw.split(":")
    try:
        nums = [float(p) for p in parts]
    except ValueError:
        return None
    if len(nums) == 2:
        return nums[0] * 60.0 + nums[1]
    if len(nums) == 3:
        return nums[0] * 3600.0 + nums[1] * 60.0 + nums[2]
    return None


def _strip_prefix(text: str, pattern: re.Pattern[str]) -> str:
    return pattern.sub("", str(text or "").strip())


def _first_nonempty(d: Dict[str, Any], keys: Sequence[str]) -> str:
    for k in keys:
        val = d.get(k)
        if isinstance(val, str) and val.strip():
            return val.strip()
    return ""


def _split_paragraphs(text: str) -> List[str]:
    cleaned = str(text or "").replace("\r\n", "\n").replace("\r", "\n").strip()
    if not cleaned:
        return []
    return [p.strip() for p in re.split(r"\n\s*\n+", cleaned) if p.strip()]


# ---------------------------------------------------------------------------
# Mode detection & normalization
# ---------------------------------------------------------------------------


def detect_bilingual(metadata: Dict[str, Any], notes: Dict[str, Any]) -> bool:
    """Auto-detect bilingual mode (`en_bilingual`) vs single-language (`zh`)."""
    if isinstance(notes.get("is_bilingual"), bool):
        return notes["is_bilingual"]
    if isinstance(notes.get("bilingual"), bool):
        return notes["bilingual"]

    # Check for explicit translations anywhere in notes
    if _first_nonempty(notes, ("summary_zh", "summary_translation", "summary_translated")):
        return True
    if notes.get("mindmap_zh") or notes.get("mindmap_parts_translated") or notes.get("takeaways_translated"):
        return True

    summary = notes.get("summary")
    if isinstance(summary, dict) and _first_nonempty(summary, ("translation", "zh", "text_zh")):
        return True

    for item in notes.get("takeaways") or []:
        if isinstance(item, dict) and _first_nonempty(item, ("translation", "zh", "text_zh")):
            return True

    for qa in (notes.get("qas") or notes.get("qa") or []):
        if isinstance(qa, dict) and (
            _first_nonempty(
                qa,
                (
                    "question_zh",
                    "question_translation",
                    "question_translated",
                    "answer_zh",
                    "answer_translation",
                    "answer_translated",
                ),
            )
        ):
            return True

    for kw in notes.get("keywords") or []:
        if isinstance(kw, dict) and (
            _first_nonempty(
                kw,
                (
                    "term_zh",
                    "term_translation",
                    "key_zh",
                    "translation",
                    "description_zh",
                    "description_translation",
                    "desc_zh",
                    "desc_translated",
                ),
            )
        ):
            return True

    for hl in notes.get("highlights") or []:
        if isinstance(hl, dict) and _first_nonempty(hl, ("translation", "zh", "text_zh", "content_zh")):
            return True

    for part in (notes.get("mindmap") or notes.get("mindmap_parts") or []):
        if isinstance(part, dict):
            if _first_nonempty(part, ("title_zh", "title_translation", "title_translated")):
                return True
            for ch in part.get("chapters") or part.get("children") or []:
                if isinstance(ch, dict):
                    if _first_nonempty(ch, ("title_zh", "title_translation", "title_translated")):
                        return True
                    for b in ch.get("bullets") or ch.get("items") or ch.get("children") or []:
                        if isinstance(b, dict) and _first_nonempty(b, ("translation", "zh", "text_zh")):
                            return True

    for ch in notes.get("chapters") or []:
        if isinstance(ch, dict):
            if _first_nonempty(
                ch,
                (
                    "title_zh",
                    "title_translation",
                    "title_translated",
                    "summary_zh",
                    "summary_translation",
                    "summary_translated",
                ),
            ):
                return True
            for t in ch.get("turns") or ch.get("transcript") or []:
                if isinstance(t, dict) and _first_nonempty(t, ("translation", "zh", "text_zh")):
                    return True

    for t in (notes.get("transcript") or notes.get("transcripts") or notes.get("turns") or []):
        if isinstance(t, dict) and _first_nonempty(t, ("translation", "zh", "text_zh")):
            return True

    lang = metadata.get("language")
    if isinstance(lang, dict) and lang.get("is_bilingual") is True:
        return True
    return False


def _extract_chapters_with_turns(
    notes: Dict[str, Any],
    fallback_transcript: Optional[List[Dict[str, Any]]] = None,
) -> List[Dict[str, Any]]:
    """Return chapters each carrying its `turns` list.

    If `notes['chapters']` does not embed `turns`, automatically assigns turns from
    `notes['transcript']` / `notes['transcripts']` / `fallback_transcript` by start time.
    """
    raw_chapters = list(notes.get("chapters") or [])
    flat_turns = list(
        notes.get("transcript")
        or notes.get("transcripts")
        or notes.get("turns")
        or fallback_transcript
        or []
    )

    if not raw_chapters and flat_turns:
        return [
            {
                "title": "Full Transcript",
                "title_zh": "完整逐字稿" if any(
                    isinstance(t, dict) and _first_nonempty(t, ("translation", "zh", "text_zh"))
                    for t in flat_turns
                ) else "",
                "time": flat_turns[0].get("time") or flat_turns[0].get("start") or 0,
                "summary": "",
                "turns": flat_turns,
            }
        ]

    # Check if chapters already contain turns
    has_embedded_turns = any(
        isinstance(ch, dict) and (ch.get("turns") or ch.get("transcript"))
        for ch in raw_chapters
    )
    if has_embedded_turns or not flat_turns:
        return raw_chapters

    # Group flat turns into chapters by timestamp
    chapters_out: List[Dict[str, Any]] = []
    starts: List[float] = []
    for ch in raw_chapters:
        ch_copy = dict(ch)
        ch_copy["turns"] = []
        chapters_out.append(ch_copy)
        st = parse_seconds(ch.get("start"))
        if st is None:
            st = parse_seconds(ch.get("start_seconds"))
        if st is None:
            st = parse_seconds(ch.get("time") or ch.get("timestamp"))
        starts.append(st if st is not None else 0.0)

    for turn in flat_turns:
        t_start = parse_seconds(turn.get("start"))
        if t_start is None:
            t_start = parse_seconds(turn.get("time") or turn.get("timestamp"))
        if t_start is None:
            t_start = 0.0
        target_idx = 0
        for idx, ch_start in enumerate(starts):
            if t_start >= ch_start - 0.5:
                target_idx = idx
            else:
                break
        chapters_out[target_idx]["turns"].append(turn)

    return chapters_out


# ---------------------------------------------------------------------------
# Section renderers (exact live `Podwise Database` format)
# ---------------------------------------------------------------------------


def render_media_block(metadata: Dict[str, Any]) -> str:
    platform = str(metadata.get("source_platform") or "").lower()
    canonical_url = canonicalize_link(
        str(metadata.get("canonical_url") or metadata.get("url") or "")
    )
    audio_info = metadata.get("audio") if isinstance(metadata.get("audio"), dict) else {}
    audio_url = str(audio_info.get("url") or metadata.get("audio_url") or "").strip()

    if platform == "youtube" or "youtube.com" in canonical_url.lower() or "youtu.be" in canonical_url.lower():
        if canonical_url:
            return f'<embed source="{escape_url_attr(canonical_url)}" />'
    if audio_url.startswith(("http://", "https://")):
        return f'<audio source="{escape_url_attr(audio_url)}" />'
    if canonical_url.startswith(("http://", "https://")) and platform == "youtube":
        return f'<embed source="{escape_url_attr(canonical_url)}" />'
    return ""


def render_summary(notes: Dict[str, Any], bilingual: bool) -> str:
    raw = notes.get("summary")
    orig_text = ""
    zh_text = ""
    if isinstance(raw, str):
        orig_text = raw
        zh_text = _first_nonempty(notes, ("summary_zh", "summary_translation", "summary_translated"))
    elif isinstance(raw, dict):
        orig_text = _first_nonempty(raw, ("text", "original", "content", "en"))
        zh_text = _first_nonempty(raw, ("translation", "zh", "text_zh", "translated"))
    if not orig_text:
        return ""

    orig_paras = _split_paragraphs(orig_text)
    zh_paras = _split_paragraphs(zh_text) if (bilingual and zh_text) else []

    blocks: List[str] = ["## Summary"]
    if not bilingual or not zh_paras:
        for p in orig_paras:
            blocks.append(escape_notion_text(p))
    elif len(orig_paras) == len(zh_paras):
        for op, zp in zip(orig_paras, zh_paras):
            blocks.append(escape_notion_text(op))
            blocks.append(f'<p color="purple_bg">\n{escape_notion_text(zp)}\n</p>')
    else:
        for op in orig_paras:
            blocks.append(escape_notion_text(op))
        for zp in zh_paras:
            blocks.append(f'<p color="purple_bg">\n{escape_notion_text(zp)}\n</p>')
    return "\n\n".join(blocks)


def render_takeaways(notes: Dict[str, Any], bilingual: bool) -> str:
    items = notes.get("takeaways") or []
    if not items:
        return ""

    if not bilingual:
        lines: List[str] = []
        for item in items:
            text = item if isinstance(item, str) else _first_nonempty(item, ("text", "original", "content"))
            if text:
                lines.append(f"- {escape_notion_text(text)}")
        if not lines:
            return ""
        return "## Takeaways\n\n" + "\n".join(lines)

    li_parts: List[str] = ["<ul>"]
    parallel_zh = notes.get("takeaways_translated") or []
    for idx, item in enumerate(items):
        if isinstance(item, str):
            text = item.strip()
            zh = str(parallel_zh[idx]).strip() if idx < len(parallel_zh) and parallel_zh[idx] else ""
        else:
            text = _first_nonempty(item, ("text", "original", "content", "en"))
            zh = _first_nonempty(item, ("translation", "zh", "text_zh", "translated"))
            if not zh and idx < len(parallel_zh) and parallel_zh[idx]:
                zh = str(parallel_zh[idx]).strip()
        if not text:
            continue
        li_parts.append(f"<li>\n{escape_notion_text(text)}\n</li>")
        if zh:
            li_parts.append(f'<li color="purple_bg">\n{escape_notion_text(zh)}\n</li>')
    if len(li_parts) == 1:
        return ""
    li_parts.append("</ul>")
    return "## Takeaways\n\n" + "\n".join(li_parts)


def render_qas(notes: Dict[str, Any], bilingual: bool) -> str:
    items = notes.get("qas") or notes.get("qa") or []
    if not items:
        return ""

    blocks: List[str] = ["## Q&A"]
    for item in items:
        if not isinstance(item, dict):
            continue
        q = _strip_prefix(_first_nonempty(item, ("question", "q")), _Q_PREFIX_RE)
        a = _strip_prefix(_first_nonempty(item, ("answer", "a")), _A_PREFIX_RE)
        if not q and not a:
            continue
        q_zh = _strip_prefix(
            _first_nonempty(item, ("question_zh", "question_translation", "question_translated", "q_zh")),
            _Q_PREFIX_RE,
        )
        a_zh = _strip_prefix(
            _first_nonempty(item, ("answer_zh", "answer_translation", "answer_translated", "a_zh")),
            _A_PREFIX_RE,
        )

        blocks.append(f"Q: {escape_notion_text(q)}")
        if bilingual and q_zh:
            blocks.append(f'<p color="purple_bg">\nQ: {escape_notion_text(q_zh)}\n</p>')
        blocks.append(f"> A: {escape_notion_text(a)}")
        if bilingual and a_zh:
            blocks.append(f'<quote color="purple_bg">\nA: {escape_notion_text(a_zh)}\n</quote>')

    return "\n\n".join(blocks) if len(blocks) > 1 else ""


def render_keywords(notes: Dict[str, Any], bilingual: bool) -> str:
    items = notes.get("keywords") or []
    if not items:
        return ""

    rows: List[str] = ['<table header-column="true">']
    for item in items:
        if not isinstance(item, dict):
            continue
        term = _first_nonempty(item, ("term", "key", "word", "name"))
        desc = _first_nonempty(item, ("description", "desc", "definition"))
        if not term and not desc:
            continue
        rows.append(f"<tr><td>{escape_notion_text(term)}</td><td>{escape_notion_text(desc)}</td></tr>")
        if bilingual:
            term_zh = _first_nonempty(item, ("term_zh", "term_translation", "key_zh", "translation"))
            desc_zh = _first_nonempty(item, ("description_zh", "description_translation", "desc_zh", "desc_translated"))
            if term_zh or desc_zh:
                t_cell = f'<span color="purple_bg">{escape_notion_text(term_zh or term)}</span>'
                d_cell = f'<span color="purple_bg">{escape_notion_text(desc_zh)}</span>' if desc_zh else ""
                rows.append(f"<tr><td>{t_cell}</td><td>{d_cell}</td></tr>")

    if len(rows) == 1:
        return ""
    rows.append("</table>")
    return "## Keywords\n\n" + "\n".join(rows)


def render_highlights(notes: Dict[str, Any], bilingual: bool) -> str:
    items = notes.get("highlights") or []
    if not items:
        return ""

    blocks: List[str] = ["## Highlights"]
    for item in items:
        if not isinstance(item, dict):
            continue
        text = _first_nonempty(item, ("text", "content", "quote"))
        if not text:
            continue
        ts = format_hhmmss(item.get("time") if item.get("time") is not None else item.get("timestamp", item.get("start")))
        zh = _first_nonempty(item, ("translation", "zh", "text_zh", "content_zh"))

        body = f'<span color="gray">({ts})<br /></span>{escape_notion_text(text)}'
        if bilingual and zh:
            body += f'<br /><span color="purple_bg">{escape_notion_text(zh)}</span>'
        blocks.append(f'<callout icon="💡" color="gray_bg">\n{body}\n</callout>')

    return "\n\n".join(blocks) if len(blocks) > 1 else ""


def _render_mindmap_tree(parts: Sequence[Dict[str, Any]], *, color_attr: str = "", use_zh: bool = False) -> str:
    """Render 2-level nested `<toggle>` blocks for Mindmap."""
    open_tag = f'<toggle color="{color_attr}">' if color_attr else "<toggle>"
    rendered_parts: List[str] = []

    for part in parts:
        if not isinstance(part, dict):
            continue
        if use_zh:
            p_title = _first_nonempty(part, ("title_zh", "title_translation", "title"))
        else:
            p_title = _first_nonempty(part, ("title", "name"))
        if not p_title:
            continue

        chapters = part.get("chapters") or part.get("children") or []
        rendered_chapters: List[str] = []
        for ch in chapters:
            if isinstance(ch, str):
                rendered_chapters.append(f"- {escape_notion_text(ch)}")
                continue
            if not isinstance(ch, dict):
                continue
            if use_zh:
                c_title = _first_nonempty(ch, ("title_zh", "title_translation", "title"))
            else:
                c_title = _first_nonempty(ch, ("title", "name"))
            bullets_raw = ch.get("bullets") or ch.get("items") or ch.get("children") or []
            bullet_lines: List[str] = []
            for b in bullets_raw:
                if isinstance(b, str):
                    b_text = b.strip()
                elif isinstance(b, dict):
                    b_text = (
                        _first_nonempty(b, ("translation", "zh", "text_zh", "text"))
                        if use_zh
                        else _first_nonempty(b, ("text", "original", "content", "title"))
                    )
                else:
                    b_text = ""
                if b_text:
                    bullet_lines.append(f"- {escape_notion_text(b_text)}")

            if c_title and bullet_lines:
                rendered_chapters.append(
                    f"{open_tag}\n{escape_notion_text(c_title)}\n\n" + "\n".join(bullet_lines) + "\n</toggle>"
                )
            elif c_title:
                rendered_chapters.append(f"{open_tag}\n{escape_notion_text(c_title)}\n</toggle>")
            elif bullet_lines:
                rendered_chapters.append("\n".join(bullet_lines))

        if rendered_chapters:
            rendered_parts.append(
                f"{open_tag}\n{escape_notion_text(p_title)}\n\n" + "\n\n".join(rendered_chapters) + "\n</toggle>"
            )
        else:
            rendered_parts.append(f"{open_tag}\n{escape_notion_text(p_title)}\n</toggle>")

    return "\n\n".join(rendered_parts)


def _mindmap_has_zh(parts: Sequence[Dict[str, Any]]) -> bool:
    for part in parts:
        if not isinstance(part, dict):
            continue
        if _first_nonempty(part, ("title_zh", "title_translation")):
            return True
        for ch in part.get("chapters") or part.get("children") or []:
            if isinstance(ch, dict):
                if _first_nonempty(ch, ("title_zh", "title_translation")):
                    return True
                for b in ch.get("bullets") or ch.get("items") or ch.get("children") or []:
                    if isinstance(b, dict) and _first_nonempty(b, ("translation", "zh", "text_zh")):
                        return True
    return False


def render_mindmap(notes: Dict[str, Any], bilingual: bool) -> str:
    parts = notes.get("mindmap") or notes.get("mindmap_parts") or []
    parts_zh = notes.get("mindmap_zh") or notes.get("mindmap_parts_translated") or []
    if not parts and not parts_zh:
        return ""

    primary_md = _render_mindmap_tree(parts, color_attr="", use_zh=False) if parts else ""
    if not bilingual:
        return f"## Mindmap\n\n{primary_md}" if primary_md else ""

    zh_md = ""
    if parts_zh:
        zh_md = _render_mindmap_tree(parts_zh, color_attr="purple_bg", use_zh=False)
    elif parts and _mindmap_has_zh(parts):
        zh_md = _render_mindmap_tree(parts, color_attr="purple_bg", use_zh=True)

    if primary_md and zh_md:
        return f"## Mindmap\n\n{primary_md}\n\n---\n\n{zh_md}"
    if primary_md:
        return f"## Mindmap\n\n{primary_md}"
    return f"## Mindmap\n\n{zh_md}"


def render_chapter_units(
    chapter: Dict[str, Any],
    bilingual: bool,
    *,
    include_divider: bool,
) -> Tuple[str, List[str]]:
    """Render a single transcript chapter into `(header_block, turn_blocks)`.

    Keeping `header_block` separate from `turn_blocks` allows exact splitting on
    chapter boundaries first, and on atomic speaker-turn boundaries if a single
    chapter exceeds `max_chunk_chars`.
    """
    title = _first_nonempty(chapter, ("title", "name")) or "Chapter"
    title_zh = _first_nonempty(chapter, ("title_zh", "title_translation", "title_translated"))
    summary = _first_nonempty(chapter, ("summary", "description"))
    summary_zh = _first_nonempty(chapter, ("summary_zh", "summary_translation", "summary_translated"))
    raw_ts = chapter.get("time")
    if raw_ts is None:
        raw_ts = chapter.get("timestamp", chapter.get("start", chapter.get("start_seconds")))
    ts = format_hhmmss(raw_ts)

    header_parts: List[str] = []
    if include_divider:
        header_parts.append("---")
    header_parts.append(f"### {escape_notion_text(title)}")
    if bilingual and title_zh:
        header_parts.append(f'<h3 color="purple_bg">\n{escape_notion_text(title_zh)}\n</h3>')

    if summary or (bilingual and summary_zh):
        callout_body = f'<span color="gray">({ts})<br /></span>{escape_notion_text(summary)}'
        if bilingual and summary_zh:
            callout_body += f'<br /><span color="purple_bg">{escape_notion_text(summary_zh)}</span>'
        header_parts.append(f'<callout icon="📝">\n{callout_body}\n</callout>')

    header_block = "\n\n".join(header_parts)

    turn_blocks: List[str] = []
    turns = chapter.get("turns") or chapter.get("transcript") or []
    for turn in turns:
        if not isinstance(turn, dict):
            continue
        speaker = (_first_nonempty(turn, ("speaker", "name")) or "Speaker").rstrip(":： ")
        text = _first_nonempty(turn, ("text", "content", "original"))
        if not text:
            continue
        zh = _first_nonempty(turn, ("translation", "zh", "text_zh"))

        # Preserve speaker + text + optional purple_bg translation as ONE atomic unit
        turn_md = f"<b><u>{escape_notion_text(speaker)}:<br /></u></b>{escape_notion_text(text)}"
        if bilingual and zh:
            turn_md += f'\n\n<p color="purple_bg">\n{escape_notion_text(zh)}\n</p>'
        turn_blocks.append(turn_md)

    return header_block, turn_blocks


# ---------------------------------------------------------------------------
# Full page rendering & chunking
# ---------------------------------------------------------------------------


def _split_xml_wrapped_block(block: str, max_chars: int) -> Optional[List[str]]:
    """Split an oversized `<table>` or `<ul>` section cleanly without breaking XML tags."""
    # Optional leading `## Heading\n\n`
    heading_prefix = ""
    body = block
    if block.startswith("## "):
        m = re.match(r"^(## [^\n]+\n\n)(.*)$", block, re.DOTALL)
        if m:
            heading_prefix, body = m.group(1), m.group(2)

    if body.startswith('<table header-column="true">\n') and body.endswith("\n</table>"):
        inner = body[len('<table header-column="true">\n') : -len("\n</table>")]
        raw_rows = [r for r in inner.splitlines() if r.strip()]
        # Group English + purple_bg Chinese row pairs together
        row_groups: List[str] = []
        i = 0
        while i < len(raw_rows):
            if i + 1 < len(raw_rows) and 'color="purple_bg"' in raw_rows[i + 1]:
                row_groups.append(raw_rows[i] + "\n" + raw_rows[i + 1])
                i += 2
            else:
                row_groups.append(raw_rows[i])
                i += 1
        open_t, close_t = '<table header-column="true">\n', "\n</table>"
        out: List[str] = []
        cur: List[str] = []
        for grp in row_groups:
            pfx = heading_prefix if not out else ""
            candidate = pfx + open_t + "\n".join(cur + [grp]) + close_t
            if cur and len(candidate) > max_chars:
                out.append((heading_prefix if not out else "") + open_t + "\n".join(cur) + close_t)
                cur = [grp]
            else:
                cur.append(grp)
        if cur:
            out.append((heading_prefix if not out else "") + open_t + "\n".join(cur) + close_t)
        return out

    if body.startswith("<ul>\n") and body.endswith("\n</ul>"):
        inner = body[len("<ul>\n") : -len("\n</ul>")]
        li_items = re.findall(r"<li(?:\s[^>]*)?>\n.*?\n</li>", inner, re.DOTALL)
        if li_items:
            li_groups: List[str] = []
            i = 0
            while i < len(li_items):
                if i + 1 < len(li_items) and li_items[i + 1].startswith('<li color="purple_bg">'):
                    li_groups.append(li_items[i] + "\n" + li_items[i + 1])
                    i += 2
                else:
                    li_groups.append(li_items[i])
                    i += 1
            open_u, close_u = "<ul>\n", "\n</ul>"
            out = []
            cur = []
            for grp in li_groups:
                pfx = heading_prefix if not out else ""
                candidate = pfx + open_u + "\n".join(cur + [grp]) + close_u
                if cur and len(candidate) > max_chars:
                    out.append((heading_prefix if not out else "") + open_u + "\n".join(cur) + close_u)
                    cur = [grp]
                else:
                    cur.append(grp)
            if cur:
                out.append((heading_prefix if not out else "") + open_u + "\n".join(cur) + close_u)
            return out

    return None


def _split_oversized_block(block: str, max_chars: int) -> List[str]:
    """Split a single oversized section/block cleanly without breaking XML wrappers."""
    if len(block) <= max_chars:
        return [block]

    xml_split = _split_xml_wrapped_block(block, max_chars)
    if xml_split is not None:
        return xml_split

    # Check if block contains top-level <toggle> parts (e.g. ## Mindmap)
    if "<toggle" in block and "</toggle>" in block:
        # Split on top-level boundaries where toggle nesting depth returns to 0
        lines = block.splitlines()
        units: List[str] = []
        buf: List[str] = []
        depth = 0
        for ln in lines:
            stripped = ln.strip()
            if stripped.startswith("<toggle"):
                if depth == 0 and buf and any(x.strip() for x in buf):
                    units.append("\n".join(buf).strip())
                    buf = []
                depth += 1
                buf.append(ln)
            elif stripped == "</toggle>":
                buf.append(ln)
                depth = max(0, depth - 1)
                if depth == 0:
                    units.append("\n".join(buf).strip())
                    buf = []
            elif depth == 0 and stripped == "---":
                if buf and any(x.strip() for x in buf):
                    units.append("\n".join(buf).strip())
                    buf = []
                units.append("---")
            else:
                buf.append(ln)
        if buf and any(x.strip() for x in buf):
            units.append("\n".join(buf).strip())
        if len(units) > 1:
            packed: List[str] = []
            cur_u: List[str] = []
            cur_l = 0
            for u in units:
                add_l = len(u) if not cur_u else (2 + len(u))
                if cur_u and cur_l + add_l > max_chars:
                    packed.append("\n\n".join(cur_u))
                    cur_u = [u]
                    cur_l = len(u)
                else:
                    cur_u.append(u)
                    cur_l += add_l
            if cur_u:
                packed.append("\n\n".join(cur_u))
            if all(len(p) <= max_chars for p in packed):
                return packed

    parts: List[str] = []
    remaining = block
    while len(remaining) > max_chars:
        cut = remaining.rfind("\n\n", 0, max_chars)
        if cut < max_chars // 3:
            cut = remaining.rfind("\n", 0, max_chars)
        if cut < max_chars // 3:
            for sep in ("。", ". ", "！", "! ", "？", "? ", "；", "; ", " "):
                pos = remaining.rfind(sep, 0, max_chars)
                if pos >= max_chars // 3:
                    cut = pos + len(sep)
                    break
        if cut <= 0:
            cut = max_chars
        parts.append(remaining[:cut].strip())
        remaining = remaining[cut:].strip()
    if remaining:
        parts.append(remaining)
    return parts


def _pack_units(units: Sequence[str], max_chars: int) -> List[str]:
    """Pack markdown blocks into chunks each <= max_chars separated by `\\n\\n`."""
    chunks: List[str] = []
    current: List[str] = []
    current_len = 0

    for unit in units:
        if not unit:
            continue
        sub_units = _split_oversized_block(unit, max_chars)
        for sub in sub_units:
            add_len = len(sub) if not current else (2 + len(sub))
            if current and current_len + add_len > max_chars:
                chunks.append("\n\n".join(current))
                current = [sub]
                current_len = len(sub)
            else:
                current.append(sub)
                current_len += add_len

    if current:
        chunks.append("\n\n".join(current))
    return chunks


def render_document_and_chunks(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    *,
    max_chunk_chars: int = DEFAULT_MAX_CHUNK_CHARS,
    fallback_transcript: Optional[List[Dict[str, Any]]] = None,
) -> Tuple[str, List[Dict[str, Any]], bool]:
    """Render full `final_podwise.md` and upload-ready chunks.

    Returns `(full_markdown, chunks_meta, is_bilingual)`.
    """
    bilingual = detect_bilingual(metadata, notes)

    # Sections 1–8 (main notes)
    main_sections: List[str] = []
    media = render_media_block(metadata)
    if media:
        main_sections.append(media)
    main_sections.append('<table-of-contents color="gray" />')

    for sec in (
        render_summary(notes, bilingual),
        render_takeaways(notes, bilingual),
        render_qas(notes, bilingual),
        render_keywords(notes, bilingual),
        render_highlights(notes, bilingual),
        render_mindmap(notes, bilingual),
    ):
        if sec:
            main_sections.append(sec)

    main_md = "\n\n".join(main_sections)

    # Section 9: Transcript (chapter-grouped)
    chapters = _extract_chapters_with_turns(notes, fallback_transcript=fallback_transcript)
    chapter_rendered: List[Tuple[str, List[str]]] = []
    for idx, ch in enumerate(chapters):
        header_blk, turn_blks = render_chapter_units(ch, bilingual, include_divider=(idx > 0))
        chapter_rendered.append((header_blk, turn_blks))

    transcript_full_parts: List[str] = []
    if chapter_rendered:
        transcript_full_parts.append("## Transcript")
        for header_blk, turn_blks in chapter_rendered:
            transcript_full_parts.append(header_blk)
            transcript_full_parts.extend(turn_blks)
    transcript_md = "\n\n".join(transcript_full_parts)

    full_md = f"{main_md}\n\n{transcript_md}".strip() if transcript_md else main_md.strip()

    # Build upload-ready chunks (each <= max_chunk_chars)
    chunks: List[Dict[str, Any]] = []

    if len(full_md) <= max_chunk_chars:
        chunks.append(
            {
                "index": 1,
                "filename": "chunk_01_main.md",
                "kind": "full_single_chunk",
                "content": full_md,
            }
        )
        return full_md, chunks, bilingual

    # Pack main sections into chunk_01_main.md (splitting only if main itself > max_chunk_chars)
    main_chunks = _pack_units(main_sections, max_chunk_chars)
    for i, content in enumerate(main_chunks, start=1):
        fname = "chunk_01_main.md" if i == 1 else f"chunk_{i:02d}_main_cont.md"
        chunks.append(
            {
                "index": len(chunks) + 1,
                "filename": fname,
                "kind": "main",
                "content": content,
            }
        )

    # Pack transcript chunks: split on chapter boundaries first, then speaker turns if a chapter > max_chunk_chars
    if chapter_rendered:
        transcript_chunks: List[str] = []
        cur_parts: List[str] = ["## Transcript"]
        cur_len = len("## Transcript")

        for header_blk, turn_blks in chapter_rendered:
            chapter_all = "\n\n".join([header_blk, *turn_blks])
            sep_len = 2 if cur_parts else 0

            # Fast path: entire chapter fits in current chunk
            if cur_len + sep_len + len(chapter_all) <= max_chunk_chars:
                cur_parts.append(chapter_all)
                cur_len += sep_len + len(chapter_all)
                continue

            # Flush current chunk if it already has chapter content (avoid leaving orphan "## Transcript")
            if len(cur_parts) > 1 or (len(cur_parts) == 1 and cur_parts[0] != "## Transcript"):
                transcript_chunks.append("\n\n".join(cur_parts))
                cur_parts = []
                cur_len = 0

            # If whole chapter fits in a fresh chunk (with any pending "## Transcript" prefix)
            prefix_len = (cur_len + 2) if cur_parts else 0
            if prefix_len + len(chapter_all) <= max_chunk_chars:
                cur_parts.append(chapter_all)
                cur_len = prefix_len + len(chapter_all)
                continue

            # Mega-chapter: split cleanly on atomic speaker turn boundaries
            units = [header_blk, *turn_blks]
            for u in units:
                for sub in _split_oversized_block(u, max_chunk_chars):
                    add_len = len(sub) if not cur_parts else (2 + len(sub))
                    if cur_parts and cur_len + add_len > max_chunk_chars:
                        transcript_chunks.append("\n\n".join(cur_parts))
                        cur_parts = [sub]
                        cur_len = len(sub)
                    else:
                        cur_parts.append(sub)
                        cur_len += add_len

        if cur_parts:
            transcript_chunks.append("\n\n".join(cur_parts))

        for content in transcript_chunks:
            idx_num = len(chunks) + 1
            chunks.append(
                {
                    "index": idx_num,
                    "filename": f"chunk_{idx_num:02d}_transcript.md",
                    "kind": "transcript",
                    "content": content,
                }
            )

    return full_md, chunks, bilingual


# ---------------------------------------------------------------------------
# Notion MCP payload builder
# ---------------------------------------------------------------------------


def build_notion_payload(
    metadata: Dict[str, Any],
    chunks: List[Dict[str, Any]],
    *,
    is_bilingual: bool,
    out_dir: Path,
    chunks_dir: Path,
    config: Dict[str, Any],
) -> Dict[str, Any]:
    """Build `notion_payload.json` ready for Notion MCP create + update calls."""
    episode = metadata.get("episode") if isinstance(metadata.get("episode"), dict) else {}
    podcast = metadata.get("podcast") if isinstance(metadata.get("podcast"), dict) else {}

    title = str(episode.get("title") or metadata.get("title") or "Untitled Episode").strip()
    podcast_name = str(podcast.get("title") or metadata.get("podcast_title") or "").strip()
    link = canonicalize_link(str(metadata.get("canonical_url") or metadata.get("url") or ""))

    pub_raw = str(
        episode.get("pub_date_cst")
        or episode.get("pub_date_utc")
        or metadata.get("pub_date")
        or metadata.get("published_at")
        or ""
    ).strip()

    properties: Dict[str, Any] = {
        "Episode": title,
        "Podcast": podcast_name,
    }
    if link:
        properties["Link"] = link

    # Antigravity's `call_mcp_tool` coerces nested object keys containing `:` or spaces
    # (like `date:Publish Time:start`) to `null`, so expose a clean MCP-safe subset.
    mcp_safe_properties: Dict[str, Any] = {
        k: v for k, v in properties.items() if ":" not in k and " " not in k
    }

    if pub_raw:
        is_dt = 1 if ("T" in pub_raw or " " in pub_raw) else 0
        properties["date:Publish Time:start"] = pub_raw
        properties["date:Publish Time:is_datetime"] = is_dt

    icon_url = str(episode.get("cover_url") or podcast.get("cover_url") or metadata.get("cover_url") or "").strip()

    chunk_entries: List[Dict[str, Any]] = []
    for ch in chunks:
        cpath = chunks_dir / ch["filename"]
        non_empty_lines = [ln for ln in ch["content"].splitlines() if ln.strip()]
        chunk_entries.append(
            {
                "index": ch["index"],
                "filename": ch["filename"],
                "path": str(cpath),
                "kind": ch["kind"],
                "char_count": len(ch["content"]),
                "mcp_tool": "notion-create-pages" if ch["index"] == 1 else "notion-update-page",
                "mcp_command": None if ch["index"] == 1 else "insert_content",
                "tail_anchor": non_empty_lines[-1] if non_empty_lines else "",
            }
        )

    return {
        "database_name": config.get("database_name", DEFAULT_NOTION_CONFIG["database_name"]),
        "database_id": config.get("database_id", DEFAULT_NOTION_CONFIG["database_id"]),
        "data_source_id": config.get("data_source_id", DEFAULT_NOTION_CONFIG["data_source_id"]),
        "data_source_url": config.get("data_source_url", DEFAULT_NOTION_CONFIG["data_source_url"]),
        "mode": "en_bilingual" if is_bilingual else "single_lang",
        "parent": {
            "data_source_id": config.get("data_source_id", DEFAULT_NOTION_CONFIG["data_source_id"]),
        },
        "icon": icon_url or None,
        "properties": properties,
        "mcp_safe_properties": mcp_safe_properties,
        "final_markdown_path": str(out_dir / "final_podwise.md"),
        "chunks_dir": str(chunks_dir),
        "total_chunks": len(chunk_entries),
        "chunks": chunk_entries,
    }


def render_episode_files(
    metadata_path: Path,
    notes_path: Path,
    out_dir: Path,
    *,
    config_path: Optional[Path] = None,
    transcript_path: Optional[Path] = None,
    max_chunk_chars: Optional[int] = None,
) -> Dict[str, Any]:
    """Read inputs, write `final_podwise.md`, `notion_chunks/*`, and `notion_payload.json`."""
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    notes = json.loads(notes_path.read_text(encoding="utf-8"))

    cfg_file = config_path or DEFAULT_CONFIG_PATH
    if cfg_file.exists():
        config = json.loads(cfg_file.read_text(encoding="utf-8"))
    else:
        config = dict(DEFAULT_NOTION_CONFIG)

    fallback_transcript: Optional[List[Dict[str, Any]]] = None
    if transcript_path and transcript_path.exists():
        raw_t = json.loads(transcript_path.read_text(encoding="utf-8"))
        if isinstance(raw_t, list):
            fallback_transcript = raw_t
        elif isinstance(raw_t, dict):
            fallback_transcript = raw_t.get("turns") or raw_t.get("transcript") or raw_t.get("transcripts")

    limit = max_chunk_chars or int(config.get("chunking", {}).get("max_chunk_chars", DEFAULT_MAX_CHUNK_CHARS))
    full_md, chunks, is_bilingual = render_document_and_chunks(
        metadata,
        notes,
        max_chunk_chars=limit,
        fallback_transcript=fallback_transcript,
    )

    out_dir.mkdir(parents=True, exist_ok=True)
    chunks_dir = out_dir / "notion_chunks"
    chunks_dir.mkdir(parents=True, exist_ok=True)

    # Clear stale chunk files from previous runs
    for old in chunks_dir.glob("chunk_*.md"):
        old.unlink()

    (out_dir / "final_podwise.md").write_text(full_md + "\n", encoding="utf-8")
    for ch in chunks:
        (chunks_dir / ch["filename"]).write_text(ch["content"] + "\n", encoding="utf-8")

    payload = build_notion_payload(
        metadata,
        chunks,
        is_bilingual=is_bilingual,
        out_dir=out_dir,
        chunks_dir=chunks_dir,
        config=config,
    )
    (out_dir / "notion_payload.json").write_text(
        json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return payload


# ---------------------------------------------------------------------------
# Self-test suite
# ---------------------------------------------------------------------------


def _assert_no_blank_line_touching_xml(md: str) -> None:
    """Verify no blank line immediately follows an opening XML tag or precedes a closing tag."""
    open_re = re.compile(r"^<(p|li|ul|quote|callout|h3|toggle|table)(\s[^>]*)?>$")
    close_re = re.compile(r"^</(p|li|ul|quote|callout|h3|toggle|table)>$")
    lines = md.splitlines()
    for i, line in enumerate(lines):
        if open_re.match(line.strip()) and i + 1 < len(lines):
            assert lines[i + 1].strip() != "", f"Blank line right after opening tag at line {i + 1}: {line!r}"
        if close_re.match(line.strip()) and i - 1 >= 0:
            assert lines[i - 1].strip() != "", f"Blank line right before closing tag at line {i + 1}: {line!r}"


def run_self_test() -> None:
    """Verify single_lang (zh), en_bilingual, escaping, chunking, and payload generation."""
    # 1) Test escaping
    esc = escape_notion_text("Cost $100 to $500, already \\$200, margin <10%, tag <script> & x<y")
    assert r"\$100" in esc and r"\$500" in esc, esc
    assert r"\\$" not in esc, f"Double-escaped dollar sign: {esc}"
    assert r"\<10%" in esc and r"\<script>" in esc and r"x\<y" in esc, esc

    # 2) Test Chinese single-language rendering against canonical metadata schema
    zh_meta = {
        "source_platform": "xiaoyuzhou",
        "canonical_url": "https://www.xiaoyuzhoufm.com/episode/example000000000000000001?s=tracking123",
        "podcast": {"title": "商业观察101", "cover_url": "https://example.com/show.jpg"},
        "episode": {
            "title": "E01｜零售定价与供应链拆解示例",
            "pub_date_cst": "2026-01-15T08:00:00+08:00",
            "cover_url": "https://example.com/ep.jpg",
        },
        "audio": {"url": "https://example.com/ep.mp3"},
        "language": {"primary": "zh-CN", "is_bilingual": False},
    }
    zh_notes = {
        "summary": "拆解线下服装 $100 成本为何卖 $500，以及库存 <20% 的生死线。",
        "takeaways": ["倍率通常 4-5 倍起", "净利 <10% 时压货极致命"],
        "qas": [{"question": "Q: 为什么商场衣服卖 $500？", "answer": "A: 因为扣点和库存成本。"}],
        "keywords": [{"term": "服装倍率", "description": "吊牌价与成本比值，通常 >4 倍且折扣后利润 <10%。"}],
        "highlights": [{"time": "07:43", "text": "20%的库存，就能让经销商一年白干。"}],
        "mindmap": [
            {
                "title": "Part 1: 定价与库存",
                "chapters": [
                    {"title": "服装倍率", "bullets": ["4-5倍起价", "库存 <20% 才安全"]},
                ],
            }
        ],
        "chapters": [
            {
                "title": "服装倍率，4-5倍起价",
                "time": 173,
                "summary": "解析传统品牌 4-5 倍定价结构。",
                "turns": [
                    {"speaker": "主播A:", "text": "现在外套动辄 $500，毛利真的高吗？"},
                    {"speaker": "嘉宾B", "text": "扣掉费用，净利率往往 <8%。"},
                ],
            },
            {
                "title": "20%的库存，就能让经销商一年白干",
                "time": "07:43",
                "summary": "库存吞噬现金流。",
                "turns": [
                    {"speaker": "嘉宾B", "text": "压下 20% 货就白干一年。"},
                ],
            },
        ],
    }

    with tempfile.TemporaryDirectory() as td:
        tdir = Path(td)
        mpath = tdir / "metadata.json"
        npath = tdir / "notes.json"
        cpath = tdir / "notion.json"
        cpath.write_text(
            json.dumps(
                {
                    "database_name": "Podcast Library",
                    "database_id": "00000000-0000-0000-0000-000000000001",
                    "data_source_id": "00000000-0000-0000-0000-000000000002",
                    "data_source_url": "collection://00000000-0000-0000-0000-000000000002",
                    "chunking": {"max_chunk_chars": DEFAULT_MAX_CHUNK_CHARS},
                }
            ),
            encoding="utf-8",
        )
        mpath.write_text(json.dumps(zh_meta, ensure_ascii=False), encoding="utf-8")
        npath.write_text(json.dumps(zh_notes, ensure_ascii=False), encoding="utf-8")
        payload = render_episode_files(mpath, npath, tdir / "out_zh", config_path=cpath)
        zh_md = (tdir / "out_zh" / "final_podwise.md").read_text(encoding="utf-8")

        assert payload["mode"] == "single_lang"
        assert payload["data_source_id"] == "00000000-0000-0000-0000-000000000002"
        assert payload["properties"]["Episode"] == zh_meta["episode"]["title"]
        assert payload["properties"]["Podcast"] == "商业观察101"
        assert payload["properties"]["Link"] == "https://www.xiaoyuzhoufm.com/episode/example000000000000000001"
        assert payload["properties"]["date:Publish Time:is_datetime"] == 1
        assert payload["mcp_safe_properties"] == {
            "Episode": zh_meta["episode"]["title"],
            "Podcast": "商业观察101",
            "Link": "https://www.xiaoyuzhoufm.com/episode/example000000000000000001",
        }
        assert all(":" not in k and " " not in k for k in payload["mcp_safe_properties"])
        assert payload["icon"] == "https://example.com/ep.jpg"
        assert '<audio source="https://example.com/ep.mp3" />' in zh_md
        assert '<table-of-contents color="gray" />' in zh_md
        assert "purple_bg" not in zh_md
        assert r"\$500" in zh_md and r"\<10%" in zh_md and r"\<8%" in zh_md
        assert "Q: 为什么商场衣服卖 \\$500？" in zh_md
        assert "> A: 因为扣点和库存成本。" in zh_md
        assert '<span color="gray">(00:07:43)<br /></span>' in zh_md
        assert '<span color="gray">(00:02:53)<br /></span>' in zh_md
        assert "<b><u>主播A:<br /></u></b>" in zh_md
        assert "主播A::" not in zh_md
        _assert_no_blank_line_touching_xml(zh_md)

    # 3) Test English-Chinese bilingual rendering + YouTube embed + multi-chunk splitting
    en_meta = {
        "source_platform": "youtube",
        "canonical_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
        "podcast": {"title": "Dwarkesh Podcast"},
        "episode": {
            "title": "Scaling Laws & AI Economics",
            "pub_date_utc": "2026-02-15",
            "cover_url": "https://img.youtube.com/vi/dQw4w9WgXcQ/maxresdefault.jpg",
        },
        "language": {"primary": "en", "is_bilingual": True},
    }
    long_turns_ch1 = [
        {
            "speaker": "Dwarkesh" if i % 2 == 0 else "Guest",
            "text": f"Turn {i}: Training cluster costs $10B and latency stays <50ms. " + ("analysis " * 25),
            "translation": f"第 {i} 轮：训练集群成本高达 $10B，延迟低于 <50ms。" + ("分析内容" * 18),
        }
        for i in range(18)
    ]
    long_turns_ch2 = [
        {
            "speaker": "Guest",
            "text": f"Ch2 Turn {i}: Inference margins improve rapidly. " + ("details " * 20),
            "translation": f"第二章第 {i} 轮：推理毛利快速提升。" + ("细节说明" * 15),
        }
        for i in range(10)
    ]
    en_notes = {
        "is_bilingual": True,
        "summary": {
            "text": "Deep dive into $10B clusters with latency <50ms.",
            "translation": "深度拆解 $10B 算力集群与 <50ms 低延迟架构。",
        },
        "takeaways": [
            {"text": "Capex crosses $10B", "translation": "资本开支突破 $10B"},
            {"text": "Latency <50ms unlocks voice", "translation": "低于 <50ms 延迟解锁语音交互"},
        ],
        "qas": [
            {
                "question": "Why does latency matter?",
                "question_zh": "为什么延迟如此重要？",
                "answer": "Users notice delays >200ms and prefer <50ms.",
                "answer_zh": "用户会察觉 >200ms 延迟，体验最佳需 <50ms。",
            }
        ],
        "keywords": [
            {
                "term": "Inference",
                "description": "Running a trained model in production.",
                "term_zh": "推理",
                "description_zh": "在生产环境中运行训练好的模型。",
            }
        ],
        "highlights": [
            {
                "time": "00:12:34",
                "text": "Compute is the new oil.",
                "translation": "算力就是新时代的石油。",
            }
        ],
        "mindmap": [
            {
                "title": "Part 1: Economics",
                "title_zh": "第一部分：经济学",
                "chapters": [
                    {
                        "title": "Cluster Capex",
                        "title_zh": "集群资本开支",
                        "bullets": [
                            {"text": "$10B training runs", "translation": "$10B 级别训练投入"}
                        ],
                    }
                ],
            }
        ],
        "chapters": [
            {
                "title": "Cluster Capex",
                "title_zh": "集群资本开支",
                "time": "00:00:00",
                "summary": "Why clusters cost $10B.",
                "summary_zh": "为何集群成本高达 $10B。",
                "turns": long_turns_ch1,
            },
            {
                "title": "Inference Margins",
                "title_zh": "推理毛利率",
                "time": "00:25:00",
                "summary": "Unit economics of serving.",
                "summary_zh": "推理服务的单位经济模型。",
                "turns": long_turns_ch2,
            },
        ],
    }

    with tempfile.TemporaryDirectory() as td:
        tdir = Path(td)
        mpath = tdir / "metadata.json"
        npath = tdir / "notes.json"
        mpath.write_text(json.dumps(en_meta, ensure_ascii=False), encoding="utf-8")
        npath.write_text(json.dumps(en_notes, ensure_ascii=False), encoding="utf-8")

        # Force tight chunk limit (3500 chars) to exercise both chapter split AND mega-chapter turn split!
        payload = render_episode_files(mpath, npath, tdir / "out_en", max_chunk_chars=3500)
        en_md = (tdir / "out_en" / "final_podwise.md").read_text(encoding="utf-8")

        assert payload["mode"] == "en_bilingual"
        assert payload["properties"]["date:Publish Time:is_datetime"] == 0
        assert '<embed source="https://www.youtube.com/watch?v=dQw4w9WgXcQ" />' in en_md
        assert '<p color="purple_bg">\n深度拆解 \\$10B 算力集群与 \\<50ms 低延迟架构。\n</p>' in en_md
        assert "<ul>\n<li>\nCapex crosses \\$10B\n</li>\n<li color=\"purple_bg\">\n资本开支突破 \\$10B\n</li>" in en_md
        assert '<quote color="purple_bg">\nA: 用户会察觉 >200ms 延迟，体验最佳需 \\<50ms。\n</quote>' in en_md
        assert '<tr><td><span color="purple_bg">推理</span></td><td><span color="purple_bg">在生产环境中运行训练好的模型。</span></td></tr>' in en_md
        assert '<br /><span color="purple_bg">算力就是新时代的石油。</span>' in en_md
        assert '<toggle color="purple_bg">\n第一部分：经济学' in en_md
        assert '<h3 color="purple_bg">\n集群资本开支\n</h3>' in en_md
        assert '<br /><span color="purple_bg">为何集群成本高达 \\$10B。</span>' in en_md
        _assert_no_blank_line_touching_xml(en_md)

        assert payload["total_chunks"] >= 4, f"Expected multi-chunk split, got {payload['total_chunks']}"
        for ch_info in payload["chunks"]:
            c_text = Path(ch_info["path"]).read_text(encoding="utf-8").strip()
            assert len(c_text) <= 3500, f"{ch_info['filename']} exceeded limit: {len(c_text)}"
            # Ensure no bilingual turn was orphaned from its purple_bg translation
            assert not c_text.startswith('<p color="purple_bg">'), (
                f"{ch_info['filename']} started with orphaned translation block!"
            )
            _assert_no_blank_line_touching_xml(c_text)

        # 4) Verify default 9000-char chunking splits >9000-char main body cleanly on `## ` headings
        #    and keeps XML tables/lists balanced across chunks!
        big_main_notes = dict(en_notes)
        big_main_notes["qas"] = [
            {
                "question": f"Substantive question {i} about $10B capex and <50ms latency?",
                "question_zh": f"关于 $10B 资本开支与 <50ms 延迟的核心问题 {i}？",
                "answer": f"Detailed answer {i} explaining scaling economics. " + ("detail " * 45),
                "answer_zh": f"详细回答 {i}，阐释规模化经济效应。" + ("深入分析内容" * 35),
            }
            for i in range(14)
        ]
        big_main_notes["keywords"] = [
            {
                "term": f"Term {i}",
                "description": f"Contextual definition {i} for scaling infrastructure. " + ("context " * 25),
                "term_zh": f"术语 {i}",
                "description_zh": f"关于基础设施规模化的语境定义 {i}。" + ("语境说明" * 20),
            }
            for i in range(25)
        ]
        big_npath = tdir / "big_notes.json"
        big_npath.write_text(json.dumps(big_main_notes, ensure_ascii=False), encoding="utf-8")
        big_payload = render_episode_files(mpath, big_npath, tdir / "out_big")
        assert DEFAULT_MAX_CHUNK_CHARS == 9000
        main_chunks = [c for c in big_payload["chunks"] if c["kind"] == "main"]
        assert len(main_chunks) >= 2, f"Expected main body >9000 chars to split cleanly, got {len(main_chunks)}"
        for ch_info in big_payload["chunks"]:
            c_text = Path(ch_info["path"]).read_text(encoding="utf-8").strip()
            assert len(c_text) <= 9000, f"{ch_info['filename']} exceeded 9000 chars: {len(c_text)}"
            assert c_text.count("<table ") == c_text.count("</table>"), f"Unbalanced <table> in {ch_info['filename']}"
            assert c_text.count("<ul>") == c_text.count("</ul>"), f"Unbalanced <ul> in {ch_info['filename']}"
            assert c_text.count("<toggle") == c_text.count("</toggle>"), f"Unbalanced <toggle> in {ch_info['filename']}"
            _assert_no_blank_line_touching_xml(c_text)

    print("ALL SELF-TESTS PASSED (zh, en_bilingual, escaping, XML hygiene, 9000-char main+transcript chunking, mcp_safe_properties).")


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Render Podwise notes to Notion-flavored Markdown + MCP chunks.")
    parser.add_argument("--metadata", type=Path, help="Path to episode metadata.json")
    parser.add_argument("--notes", type=Path, help="Path to synthesized notes.json")
    parser.add_argument("--out-dir", type=Path, help="Output directory for final_podwise.md, notion_chunks/, notion_payload.json")
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG_PATH, help="Path to config/notion.json")
    parser.add_argument("--transcript", type=Path, default=None, help="Optional fallback transcript JSON if turns aren't inside notes.json")
    parser.add_argument("--max-chunk-chars", type=int, default=None, help="Override max characters per upload chunk (default 9000)")
    parser.add_argument("--self-test", action="store_true", help="Run built-in verification test suite")
    args = parser.parse_args(argv)

    if args.self_test:
        run_self_test()
        return 0

    if not (args.metadata and args.notes and args.out_dir):
        parser.error("--metadata, --notes, and --out-dir are required unless --self-test is passed.")

    payload = render_episode_files(
        args.metadata,
        args.notes,
        args.out_dir,
        config_path=args.config,
        transcript_path=args.transcript,
        max_chunk_chars=args.max_chunk_chars,
    )
    print(
        json.dumps(
            {
                "status": "ok",
                "mode": payload["mode"],
                "final_markdown_path": payload["final_markdown_path"],
                "total_chunks": payload["total_chunks"],
                "chunks": [{"filename": c["filename"], "char_count": c["char_count"]} for c in payload["chunks"]],
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
