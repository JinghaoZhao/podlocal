"""Multi-format Podwise exporters (100% Python stdlib, zero external deps).

Supported export targets:
- Obsidian-native Markdown (`export_obsidian`): YAML frontmatter, Obsidian callouts
  (`[!summary]`, `[!tip]`, `[!quote]`, `[!note]`), `[[keyword]]` glossary table,
  nested Mindmap bullets, and timestamped speaker turns (with clean bilingual support).
- SubRip & WebVTT subtitles (`export_srt`, `export_vtt`): speaker-prefixed cues with
  optional 2nd-line bilingual translations.
- Standalone offline HTML Reader (`export_standalone_html`): single-file Apple/Podwise
  editorial reader with Light/Dark mode, EN/Bilingual/ZH switcher, `purple_bg` styling,
  collapsible Mindmap `<details>`, and zero external CDN requests.
- Notion-flavored Markdown (`export_notion_markdown`): delegates to `render_notion_md`.
- Direct Notion REST API v2022-06-28 (`export_notion_rest_api`): creates a Notion page
  in a database and appends children cleanly in `<= 100`-block chunks via `urllib.request`.
"""

from __future__ import annotations

import csv
from html import escape as html_escape
import io
import json
import os
from pathlib import Path
import re
from typing import Any, Dict, List, Optional, Sequence, Tuple, Union
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from podcast_pipeline.config_store import get_target_language_info
from podcast_pipeline.render_notion_md import (
    canonicalize_link,
    detect_bilingual,
    format_hhmmss,
    parse_seconds,
    render_document_and_chunks,
)
from podcast_pipeline.synthesize import normalize_notes_for_ui

NOTION_API_BASE = "https://api.notion.com/v1"
NOTION_API_VERSION = "2022-06-28"
NOTION_MAX_BLOCKS_PER_REQUEST = 100
NOTION_MAX_RICH_TEXT_CHARS = 1900

_TAG_SANITIZE_RE = re.compile(r"[^0-9A-Za-z\u4e00-\u9fff_-]+")


# ---------------------------------------------------------------------------
# Shared metadata & turn helpers
# ---------------------------------------------------------------------------


def _extract_meta_fields(metadata: Dict[str, Any], notes: Dict[str, Any]) -> Dict[str, Any]:
    meta = metadata if isinstance(metadata, dict) else {}
    episode = meta.get("episode") if isinstance(meta.get("episode"), dict) else {}
    podcast = meta.get("podcast") if isinstance(meta.get("podcast"), dict) else {}

    title = str(episode.get("title") or meta.get("title") or "Untitled Episode").strip()
    podcast_title = str(podcast.get("title") or meta.get("podcast_title") or "").strip()
    source_platform = str(meta.get("source_platform") or "local").strip()
    url = canonicalize_link(str(meta.get("canonical_url") or meta.get("url") or ""))
    published = str(
        episode.get("pub_date_cst")
        or episode.get("pub_date_utc")
        or meta.get("published_date")
        or meta.get("pub_date")
        or ""
    ).strip()
    dur_sec = int(episode.get("duration_seconds") or meta.get("duration_seconds") or 0)
    dur_fmt = str(episode.get("duration_formatted") or format_hhmmss(dur_sec))
    cover_url = str(
        episode.get("cover_url") or podcast.get("cover_url") or meta.get("cover_url") or ""
    ).strip()

    # Collect unique speakers from notes speaker_map, turns, and metadata shownotes
    speakers: List[str] = []
    seen: set[str] = set()

    def _add_spk(name: Any) -> None:
        s = str(name or "").strip().rstrip(":： ")
        if s and s not in seen:
            seen.add(s)
            speakers.append(s)

    spk_map = notes.get("speaker_map")
    if isinstance(spk_map, dict):
        for v in spk_map.values():
            _add_spk(v)
    for ch in notes.get("chapters") or []:
        if isinstance(ch, dict):
            for t in ch.get("turns") or []:
                if isinstance(t, dict):
                    _add_spk(t.get("speaker"))
    for s in meta.get("speakers_from_shownotes") or []:
        if isinstance(s, dict):
            _add_spk(s.get("name"))
        elif isinstance(s, str):
            _add_spk(s)

    return {
        "episode_id": str(meta.get("episode_id") or notes.get("episode_id") or ""),
        "title": title,
        "podcast": podcast_title,
        "source": source_platform,
        "url": url,
        "published": published,
        "duration": dur_fmt,
        "duration_seconds": dur_sec,
        "cover_url": cover_url,
        "speakers": speakers,
    }


def _yaml_scalar(value: Any) -> str:
    """Safely encode a scalar value for YAML frontmatter."""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    text = str(value or "").replace("\r\n", " ").replace("\n", " ").strip()
    return json.dumps(text, ensure_ascii=False)


def _md_table_cell(text: str) -> str:
    return str(text or "").replace("\r\n", "\n").replace("\n", "<br>").replace("|", "\\|").strip()


def _obsidian_callout_lines(callout_type: str, title: str, body_lines: Sequence[str]) -> str:
    out = [f"> [!{callout_type}] {title}".rstrip()]
    for line in body_lines:
        if line == "":
            out.append(">")
        else:
            out.append(f"> {line}")
    return "\n".join(out)


def _extract_flat_turns(
    notes_or_transcript: Union[Dict[str, Any], Sequence[Dict[str, Any]]]
) -> Tuple[List[Dict[str, Any]], bool]:
    """Extract chronological turns and inferred bilingual flag from notes or transcript_raw."""
    if isinstance(notes_or_transcript, (list, tuple)):
        turns = [t for t in notes_or_transcript if isinstance(t, dict)]
        has_tr = any(bool(t.get("translation") or t.get("zh") or t.get("text_zh")) for t in turns)
        return turns, has_tr

    if not isinstance(notes_or_transcript, dict):
        return [], False

    data = notes_or_transcript
    turns: List[Dict[str, Any]] = []
    if data.get("chapters"):
        for ch in data.get("chapters") or []:
            if isinstance(ch, dict):
                for t in (ch.get("turns") or ch.get("transcript") or []):
                    if isinstance(t, dict):
                        turns.append(t)
    if not turns:
        raw = data.get("turns") or data.get("transcript") or data.get("transcripts") or []
        turns = [t for t in raw if isinstance(t, dict)]

    is_bi = detect_bilingual({}, data) or any(
        bool(t.get("translation") or t.get("zh") or t.get("text_zh")) for t in turns
    )
    return turns, is_bi


def _compute_turn_timings(turns: Sequence[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Ensure every turn has clean numeric `start` and `end` (with `end > start`)."""
    prepared: List[Dict[str, Any]] = []
    for t in turns:
        text = str(t.get("text") or t.get("content") or t.get("original") or "").strip()
        if not text:
            continue
        start = parse_seconds(t.get("start"))
        if start is None:
            start = parse_seconds(t.get("time") or t.get("timestamp"))
        if start is None:
            start = 0.0
        end = parse_seconds(t.get("end"))
        speaker = str(t.get("speaker") or t.get("name") or "").strip().rstrip(":： ")
        zh = str(t.get("translation") or t.get("zh") or t.get("text_zh") or "").strip()
        prepared.append(
            {
                "start": max(0.0, float(start)),
                "end": float(end) if (end is not None and end > start) else None,
                "speaker": speaker,
                "text": text,
                "translation": zh,
            }
        )

    for idx, item in enumerate(prepared):
        if item["end"] is None or item["end"] <= item["start"]:
            next_start = prepared[idx + 1]["start"] if idx + 1 < len(prepared) else None
            est_dur = max(2.0, min(12.0, len(item["text"]) / 14.0))
            if next_start is not None and next_start > item["start"] + 0.25:
                item["end"] = min(next_start, item["start"] + max(est_dur, 6.0))
            else:
                item["end"] = item["start"] + est_dur
    return prepared


def _format_subtitle_ts(seconds: float, *, sep: str) -> str:
    ms_total = max(0, int(round(seconds * 1000)))
    hours, rem = divmod(ms_total, 3_600_000)
    minutes, rem = divmod(rem, 60_000)
    secs, ms = divmod(rem, 1_000)
    return f"{hours:02d}:{minutes:02d}:{secs:02d}{sep}{ms:03d}"


# ---------------------------------------------------------------------------
# 1. Obsidian Markdown Exporter
# ---------------------------------------------------------------------------


def export_obsidian(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    out_path: Optional[Union[Path, str]] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
    split_transcript: bool = False,
    transcript_subdir: str = "Transcripts",
) -> str:
    """Render Obsidian-native Markdown with YAML frontmatter, callouts, and `[[wiki-links]]`.

    When `split_transcript=True`, the full speaker-labeled transcript is placed in a
    separate companion note under `<transcript_subdir>/<stem>-transcript.md` (written
    alongside `out_path` when provided) and linked via `[[wiki-link]]` from the main
    episode note so daily Obsidian search stays focused on summaries and highlights.
    """
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])
    target_lang_code = norm.get("target_language") or ("zh" if bilingual else None)
    target_lang_info = get_target_language_info(target_lang_code) if bilingual else None
    target_lang_label = target_lang_info["native_label"] if target_lang_info else "Translation"
    target_lang_short = (target_lang_code or "zh").upper()

    tags: List[str] = ["podcast"]
    plat_tag = _TAG_SANITIZE_RE.sub("-", info["source"].lower()).strip("-")
    if plat_tag and plat_tag not in tags:
        tags.append(plat_tag)
    if bilingual:
        tags.append("bilingual")
    for kw in (norm.get("keywords") or [])[:5]:
        t = _TAG_SANITIZE_RE.sub("-", str(kw.get("term") or "").lower()).strip("-")
        if t and len(t) <= 32 and t not in tags:
            tags.append(t)

    # YAML frontmatter
    fm: List[str] = [
        "---",
        f"title: {_yaml_scalar(info['title'])}",
        f"podcast: {_yaml_scalar(info['podcast'])}",
        f"source: {_yaml_scalar(info['source'])}",
        f"url: {_yaml_scalar(info['url'])}",
        f"published: {_yaml_scalar(info['published'])}",
        f"duration: {_yaml_scalar(info['duration'])}",
        f"duration_seconds: {info['duration_seconds']}",
        f"bilingual: {_yaml_scalar(bilingual)}",
        *([f"target_language: {_yaml_scalar(target_lang_code)}"] if (bilingual and target_lang_code) else []),
        f"episode_id: {_yaml_scalar(info['episode_id'])}",
    ]
    if info["cover_url"]:
        fm.append(f"cover: {_yaml_scalar(info['cover_url'])}")
    if info["speakers"]:
        fm.append("speakers:")
        for spk in info["speakers"]:
            fm.append(f"  - {_yaml_scalar(spk)}")
    else:
        fm.append("speakers: []")
    fm.append("tags:")
    for tag in tags:
        fm.append(f"  - {tag}")
    fm.append('exported_by: "PodLocal (https://podlocal.madvincent.app)"')
    fm.append("---")

    sections: List[str] = ["\n".join(fm)]

    # Header block
    header_lines: List[str] = [f"# {info['title']}"]
    meta_bits: List[str] = []
    if info["podcast"]:
        meta_bits.append(f"**Podcast:** [[{info['podcast']}]]")
    if info["published"]:
        meta_bits.append(f"**Published:** {info['published'][:10]}")
    if info["duration"]:
        meta_bits.append(f"**Duration:** `{info['duration']}`")
    if info["url"]:
        meta_bits.append(f"[Original Episode]({info['url']})")
    if meta_bits:
        header_lines.append(" · ".join(meta_bits))
    sections.append("\n\n".join(header_lines))

    # Summary
    summary = norm.get("summary") or {}
    if summary.get("text"):
        sum_lines: List[str] = []
        for para in str(summary["text"]).splitlines():
            p = para.strip()
            if p:
                if sum_lines:
                    sum_lines.append("")
                sum_lines.append(p)
        if bilingual and summary.get("translation"):
            sum_lines.append("")
            for para in str(summary["translation"]).splitlines():
                p = para.strip()
                if p:
                    sum_lines.append(f"*{p}*")
        sections.append("## Summary\n\n" + _obsidian_callout_lines("summary", "Overview", sum_lines))

    # Takeaways
    takeaways = norm.get("takeaways") or []
    if takeaways:
        tw_lines: List[str] = []
        for idx, item in enumerate(takeaways, start=1):
            tw_lines.append(f"{idx}. {item['text']}")
            if bilingual and item.get("translation"):
                tw_lines.append(f"   - *{item['translation']}*")
        sections.append("## Takeaways\n\n" + _obsidian_callout_lines("tip", "Key Takeaways", tw_lines))

    # Q&A
    qas = norm.get("qas") or []
    if qas:
        qa_blocks: List[str] = ["## Q&A"]
        for idx, qa in enumerate(qas, start=1):
            q_head = f"### Q{idx}: {qa['question']}"
            parts = [q_head]
            if bilingual and qa.get("question_zh"):
                parts.append(f"*{qa['question_zh']}*")
            parts.append(f"> {qa['answer']}")
            if bilingual and qa.get("answer_zh"):
                parts.append(f">\n> *{qa['answer_zh']}*")
            qa_blocks.append("\n\n".join(parts))
        sections.append("\n\n".join(qa_blocks))

    # Keywords glossary with Obsidian [[wiki-links]]
    keywords = norm.get("keywords") or []
    if keywords:
        if bilingual:
            tbl = ["## Keywords", "", f"| Term | {target_lang_label} | Description |", "| --- | --- | --- |"]
            for kw in keywords:
                term_link = f"[[{_md_table_cell(kw['term'])}]]"
                zh_cell = _md_table_cell(kw.get("term_zh") or "")
                desc = _md_table_cell(kw.get("description") or "")
                if kw.get("description_zh"):
                    desc += f"<br>*{_md_table_cell(kw['description_zh'])}*"
                tbl.append(f"| {term_link} | {zh_cell} | {desc} |")
        else:
            tbl = ["## Keywords", "", "| Term | Description |", "| --- | --- |"]
            for kw in keywords:
                term_link = f"[[{_md_table_cell(kw['term'])}]]"
                desc = _md_table_cell(kw.get("description") or "")
                tbl.append(f"| {term_link} | {desc} |")
        sections.append("\n".join(tbl))

    # Highlights
    highlights = norm.get("highlights") or []
    if highlights:
        hl_blocks: List[str] = ["## Highlights"]
        for hl in highlights:
            title_parts = [hl.get("time") or "00:00:00"]
            if hl.get("speaker"):
                title_parts.append(hl["speaker"])
            hl_lines = [f"“{hl['text']}”"]
            if bilingual and hl.get("translation"):
                hl_lines.append("")
                hl_lines.append(f"*{hl['translation']}*")
            hl_blocks.append(_obsidian_callout_lines("quote", " — ".join(title_parts), hl_lines))
        sections.append("\n\n".join(hl_blocks))

    # Mentioned Books, Papers & Tools (v1.3 Resources Vault)
    resources = norm.get("resources") or []
    if resources:
        res_lines: List[str] = ["## Mentioned Books, Papers & Tools", ""]
        for res in resources:
            cat = str(res.get("category") or "Link").strip()
            title_wiki = f"[[{_md_table_cell(res['title'])}]]"
            ts_part = f" (`{res['time']}`)" if res.get("time") else ""
            ctx_part = f" — {res['context']}" if res.get("context") else ""
            url_part = f" · [Link]({res['url']})" if res.get("url") else ""
            res_lines.append(f"- **{cat}:** {title_wiki}{ts_part}{ctx_part}{url_part}")
        sections.append("\n".join(res_lines))

    # Mindmap (nested bullets)
    mindmap = norm.get("mindmap") or []
    if mindmap:
        mm_lines: List[str] = ["## Mindmap", ""]
        for part in mindmap:
            p_label = f"**{part['title']}**"
            if bilingual and part.get("title_zh"):
                p_label += f" — *{part['title_zh']}*"
            mm_lines.append(f"- {p_label}")
            for ch in part.get("chapters") or []:
                c_label = f"**{ch['title']}**"
                if bilingual and ch.get("title_zh"):
                    c_label += f" — *{ch['title_zh']}*"
                mm_lines.append(f"  - {c_label}")
                for b in ch.get("bullets") or []:
                    b_line = b["text"]
                    if bilingual and b.get("translation"):
                        b_line += f" *({target_lang_short}: {b['translation']})*"
                    mm_lines.append(f"    - {b_line}")
        sections.append("\n".join(mm_lines))

    # Transcript (inline or split into companion note under `transcript_subdir`)
    chapters = norm.get("chapters") or []
    transcript_note_content: Optional[str] = None
    transcript_rel_link: Optional[str] = None
    transcript_dest: Optional[Path] = None
    if chapters:
        tr_blocks: List[str] = ["## Transcript"]
        for ch in chapters:
            ch_heading = f"### {ch['title']} (`{ch['time']}`)"
            if bilingual and ch.get("title_zh"):
                ch_heading += f"\n*{ch['title_zh']}*"
            tr_blocks.append(ch_heading)

            if ch.get("summary") or (bilingual and ch.get("summary_zh")):
                note_lines: List[str] = []
                if ch.get("summary"):
                    note_lines.append(ch["summary"])
                if bilingual and ch.get("summary_zh"):
                    if note_lines:
                        note_lines.append("")
                    note_lines.append(f"*{ch['summary_zh']}*")
                tr_blocks.append(_obsidian_callout_lines("note", f"Chapter Summary ({ch['time']})", note_lines))

            for turn in ch.get("turns") or []:
                line = f"**[{turn['time']}] {turn['speaker']}:** {turn['text']}"
                if bilingual and turn.get("translation"):
                    line += f"\n> *{turn['translation']}*"
                tr_blocks.append(line)

        if split_transcript:
            clean_subdir = transcript_subdir.strip().strip("/\\") or "Transcripts"
            note_stem = Path(out_path).stem if out_path is not None else (info["episode_id"] or "episode")
            tr_stem = f"{note_stem}-transcript"
            transcript_rel_link = f"{clean_subdir}/{tr_stem}"
            # Add transcript property to main note frontmatter so Dataview/Bases can link directly
            fm_lines = sections[0].splitlines()
            if fm_lines and fm_lines[-1] == "---":
                fm_lines.insert(-1, f'transcript: "[[{transcript_rel_link}]]"')
                sections[0] = "\n".join(fm_lines)

            sections.append(
                "## Transcript\n\n"
                + _obsidian_callout_lines(
                    "info",
                    "Full Transcript (Split Note)",
                    [
                        f"Kept in a separate file to keep daily vault search clean: [[{transcript_rel_link}|Open Full Speaker-Labeled Transcript]]"
                    ],
                )
            )

            tr_fm = [
                "---",
                "type: podcast-transcript",
                f"title: {_yaml_scalar(info['title'] + ' — Transcript')}",
                f"podcast: {_yaml_scalar(info['podcast'])}",
                f"episode_id: {_yaml_scalar(info['episode_id'])}",
                f'episode_note: "[[{note_stem}]]"',
                "tags:",
                "  - podcast-transcript",
                'exported_by: "PodLocal (https://podlocal.madvincent.app)"',
                "---",
            ]
            tr_header = f"# {info['title']} — Full Transcript\n\n**Episode Note:** [[{note_stem}]]"
            transcript_note_content = "\n\n".join(["\n".join(tr_fm), tr_header, "\n\n".join(tr_blocks)]).strip() + "\n"
            if out_path is not None:
                dest_parent = Path(out_path).parent
                transcript_dest = dest_parent / clean_subdir / f"{tr_stem}.md"
        else:
            sections.append("\n\n".join(tr_blocks))

    rendered = "\n\n".join(s for s in sections if s).strip() + "\n"
    if out_path is not None:
        dest = Path(out_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(rendered, encoding="utf-8")
        if transcript_dest is not None and transcript_note_content is not None:
            transcript_dest.parent.mkdir(parents=True, exist_ok=True)
            transcript_dest.write_text(transcript_note_content, encoding="utf-8")
    return rendered


# ---------------------------------------------------------------------------
# 2. SRT & WebVTT Subtitle Exporters
# ---------------------------------------------------------------------------


def export_srt(
    notes_or_transcript: Union[Dict[str, Any], Sequence[Dict[str, Any]]],
    *,
    bilingual: Optional[bool] = None,
) -> str:
    """Export valid SubRip (`.srt`) subtitles with speaker prefixes & optional bilingual line."""
    raw_turns, auto_bi = _extract_flat_turns(notes_or_transcript)
    use_bi = auto_bi if bilingual is None else bilingual
    timed = _compute_turn_timings(raw_turns)

    cues: List[str] = []
    for idx, t in enumerate(timed, start=1):
        start_s = _format_subtitle_ts(t["start"], sep=",")
        end_s = _format_subtitle_ts(t["end"], sep=",")
        prefix = f"[{t['speaker']}] " if t["speaker"] else ""
        lines = [f"{idx}", f"{start_s} --> {end_s}", f"{prefix}{t['text']}"]
        if use_bi and t["translation"]:
            lines.append(t["translation"])
        cues.append("\n".join(lines))

    return ("\n\n".join(cues) + "\n") if cues else ""


def export_vtt(
    notes_or_transcript: Union[Dict[str, Any], Sequence[Dict[str, Any]]],
    *,
    bilingual: Optional[bool] = None,
) -> str:
    """Export valid WebVTT (`.vtt`) subtitles with speaker prefixes & optional bilingual line."""
    raw_turns, auto_bi = _extract_flat_turns(notes_or_transcript)
    use_bi = auto_bi if bilingual is None else bilingual
    timed = _compute_turn_timings(raw_turns)

    cues: List[str] = ["WEBVTT"]
    for t in timed:
        start_s = _format_subtitle_ts(t["start"], sep=".")
        end_s = _format_subtitle_ts(t["end"], sep=".")
        prefix = f"[{t['speaker']}] " if t["speaker"] else ""
        lines = [f"{start_s} --> {end_s}", f"{prefix}{t['text']}"]
        if use_bi and t["translation"]:
            lines.append(t["translation"])
        cues.append("\n".join(lines))

    return "\n\n".join(cues) + "\n"


# ---------------------------------------------------------------------------
# 3. Standalone Offline HTML Reader Exporter
# ---------------------------------------------------------------------------


def _esc(val: Any) -> str:
    return html_escape(str(val or ""), quote=True)


def _nl2br(val: Any) -> str:
    return "<br>".join(_esc(line) for line in str(val or "").splitlines())


def export_standalone_html(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Render a self-contained, zero-CDN offline Podwise HTML reader."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])
    target_lang_code = norm.get("target_language") or ("zh" if bilingual else None)
    target_lang_label = (
        get_target_language_info(target_lang_code)["native_label"] if bilingual else ""
    )

    def _zh_div(text: Optional[str], extra_cls: str = "") -> str:
        if not (bilingual and text):
            return ""
        cls = f"zh-block {extra_cls}".strip()
        return f'<div class="{cls}">{_nl2br(text)}</div>'

    # Summary HTML
    summary_html = ""
    if norm["summary"].get("text"):
        paras = [
            f"<p class=\"en-text\">{_esc(p.strip())}</p>"
            for p in str(norm["summary"]["text"]).split("\n\n")
            if p.strip()
        ]
        zh_part = _zh_div(norm["summary"].get("translation"))
        summary_html = (
            '<section id="summary" class="card"><h2>Summary</h2>'
            + "".join(paras)
            + zh_part
            + "</section>"
        )

    # Takeaways HTML
    takeaways_html = ""
    if norm["takeaways"]:
        items_html: List[str] = []
        for item in norm["takeaways"]:
            items_html.append(
                f'<li><div class="en-text">{_esc(item["text"])}</div>'
                f'{_zh_div(item.get("translation"), "zh-inline")}</li>'
            )
        takeaways_html = (
            '<section id="takeaways" class="card"><h2>Takeaways</h2>'
            '<ul class="takeaway-list">' + "".join(items_html) + "</ul></section>"
        )

    # Q&A HTML
    qas_html = ""
    if norm["qas"]:
        qa_cards: List[str] = []
        for qa in norm["qas"]:
            qa_cards.append(
                '<div class="qa-item">'
                f'<div class="qa-q en-text">Q: {_esc(qa["question"])}</div>'
                f'{_zh_div("Q: " + qa["question_zh"] if qa.get("question_zh") else None, "zh-compact")}'
                f'<blockquote class="qa-a"><div class="en-text">{_esc(qa["answer"])}</div>'
                f'{_zh_div(qa.get("answer_zh"), "zh-compact")}</blockquote>'
                "</div>"
            )
        qas_html = '<section id="qa" class="card"><h2>Q&amp;A</h2>' + "".join(qa_cards) + "</section>"

    # Keywords HTML
    keywords_html = ""
    if norm["keywords"]:
        rows: List[str] = []
        for kw in norm["keywords"]:
            term_zh = f'<div class="kw-zh">{_esc(kw["term_zh"])}</div>' if (bilingual and kw.get("term_zh")) else ""
            rows.append(
                "<tr>"
                f'<th scope="row"><div class="en-text">{_esc(kw["term"])}</div>{term_zh}</th>'
                f'<td><div class="en-text">{_esc(kw["description"])}</div>'
                f'{_zh_div(kw.get("description_zh"), "zh-compact")}</td>'
                "</tr>"
            )
        keywords_html = (
            '<section id="keywords" class="card"><h2>Keywords</h2>'
            '<table class="kw-table"><tbody>' + "".join(rows) + "</tbody></table></section>"
        )

    # Highlights HTML
    highlights_html = ""
    if norm["highlights"]:
        hls: List[str] = []
        for hl in norm["highlights"]:
            spk = f'<span class="spk-tag">{_esc(hl["speaker"])}</span>' if hl.get("speaker") else ""
            hls.append(
                '<div class="highlight-card">'
                f'<div class="hl-meta"><span class="ts-pill">{_esc(hl["time"])}</span>{spk}</div>'
                f'<div class="hl-text en-text">“{_esc(hl["text"])}”</div>'
                f'{_zh_div(hl.get("translation"), "zh-compact")}'
                "</div>"
            )
        highlights_html = '<section id="highlights" class="card"><h2>Highlights</h2>' + "".join(hls) + "</section>"

    # Mindmap HTML (collapsible <details>)
    mindmap_html = ""
    if norm["mindmap"]:
        parts_html: List[str] = []
        for part in norm["mindmap"]:
            p_zh = (
                f' <span class="mm-zh">{_esc(part["title_zh"])}</span>'
                if (bilingual and part.get("title_zh"))
                else ""
            )
            ch_details: List[str] = []
            for ch in part.get("chapters") or []:
                c_zh = (
                    f' <span class="mm-zh">{_esc(ch["title_zh"])}</span>'
                    if (bilingual and ch.get("title_zh"))
                    else ""
                )
                bullets = "".join(
                    f'<li><span class="en-text">{_esc(b["text"])}</span>'
                    f'{_zh_div(b.get("translation"), "zh-compact")}</li>'
                    for b in (ch.get("bullets") or [])
                )
                ch_details.append(
                    f'<details class="mm-chapter" open><summary><span class="en-text">{_esc(ch["title"])}</span>{c_zh}</summary>'
                    f"<ul>{bullets}</ul></details>"
                )
            parts_html.append(
                f'<details class="mm-part" open><summary><span class="en-text">{_esc(part["title"])}</span>{p_zh}</summary>'
                f'<div class="mm-children">{"".join(ch_details)}</div></details>'
            )
        mindmap_html = '<section id="mindmap" class="card"><h2>Mindmap</h2>' + "".join(parts_html) + "</section>"

    # Transcript HTML
    transcript_html = ""
    if norm["chapters"]:
        ch_blocks: List[str] = []
        for ch in norm["chapters"]:
            turns_html = "".join(
                '<div class="turn">'
                f'<div class="turn-head"><span class="turn-spk">{_esc(t["speaker"])}</span>'
                f'<span class="ts-pill">{_esc(t["time"])}</span></div>'
                f'<div class="turn-text en-text">{_esc(t["text"])}</div>'
                f'{_zh_div(t.get("translation"), "zh-compact")}'
                "</div>"
                for t in (ch.get("turns") or [])
            )
            ch_sum = ""
            if ch.get("summary") or (bilingual and ch.get("summary_zh")):
                ch_sum = (
                    '<div class="ch-summary">'
                    f'<div class="en-text">{_esc(ch.get("summary") or "")}</div>'
                    f'{_zh_div(ch.get("summary_zh"), "zh-compact")}'
                    "</div>"
                )
            ch_blocks.append(
                '<article class="chapter">'
                f'<div class="ch-head"><span class="ts-pill">{_esc(ch["time"])}</span>'
                f'<h3><span class="en-text">{_esc(ch["title"])}</span></h3></div>'
                f'{_zh_div(ch.get("title_zh"), "zh-title")}'
                f"{ch_sum}"
                f'<div class="turns">{turns_html}</div>'
                "</article>"
            )
        transcript_html = (
            '<section id="transcript" class="card"><h2>Transcript</h2>'
            + "".join(ch_blocks)
            + "</section>"
        )

    lang_controls = (
        '<div class="segmented" role="group" aria-label="Language mode">'
        f'<button type="button" data-lang="bilingual" class="active">Original + {_esc(target_lang_label)}</button>'
        '<button type="button" data-lang="orig">Original</button>'
        f'<button type="button" data-lang="zh">{_esc(target_lang_label)}</button>'
        "</div>"
        if bilingual
        else ""
    )

    speakers_pills = "".join(f'<span class="pill">{_esc(s)}</span>' for s in info["speakers"])
    source_link = (
        f'<a class="source-link" href="{_esc(info["url"])}" target="_blank" rel="noopener noreferrer">Open Source ↗</a>'
        if info["url"].startswith(("http://", "https://"))
        else ""
    )

    return f"""<!DOCTYPE html>
<html lang="en" data-lang-mode="bilingual">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>{_esc(info["title"])} — PodLocal</title>
<style>
:root {{
  --bg: #f8f9fb;
  --surface: #ffffff;
  --surface-alt: #f3f4f8;
  --text: #111827;
  --muted: #6b7280;
  --border: #e5e7eb;
  --accent: #7c3aed;
  --purple-bg: #f3e8ff;
  --purple-border: #c4b5fd;
  --purple-text: #3b0764;
  --radius: 14px;
}}
@media (prefers-color-scheme: dark) {{
  :root:not([data-theme="light"]) {{
    --bg: #0b0d12;
    --surface: #141720;
    --surface-alt: #1c202c;
    --text: #f3f4f6;
    --muted: #9ca3af;
    --border: #262b38;
    --accent: #a78bfa;
    --purple-bg: rgba(139, 92, 246, 0.16);
    --purple-border: rgba(167, 139, 250, 0.4);
    --purple-text: #ede9fe;
  }}
}}
:root[data-theme="dark"] {{
  --bg: #0b0d12;
  --surface: #141720;
  --surface-alt: #1c202c;
  --text: #f3f4f6;
  --muted: #9ca3af;
  --border: #262b38;
  --accent: #a78bfa;
  --purple-bg: rgba(139, 92, 246, 0.16);
  --purple-border: rgba(167, 139, 250, 0.4);
  --purple-text: #ede9fe;
}}
* {{ box-sizing: border-box; }}
body {{
  margin: 0;
  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Inter", "PingFang SC", "Hiragino Sans GB", sans-serif;
  background: var(--bg);
  color: var(--text);
  line-height: 1.65;
  -webkit-font-smoothing: antialiased;
}}
.wrap {{ max-width: 900px; margin: 0 auto; padding: 28px 20px 80px; }}
.topbar {{
  position: sticky; top: 0; z-index: 20;
  background: color-mix(in srgb, var(--bg) 88%, transparent);
  backdrop-filter: blur(12px);
  border-bottom: 1px solid var(--border);
  padding: 10px 20px;
}}
.topbar-inner {{
  max-width: 900px; margin: 0 auto;
  display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px;
}}
.nav {{ display: flex; flex-wrap: wrap; gap: 6px; }}
.nav a {{
  text-decoration: none; color: var(--muted); font-size: 13px; font-weight: 500;
  padding: 5px 10px; border-radius: 999px; transition: background 0.15s, color 0.15s;
}}
.nav a:hover {{ background: var(--surface-alt); color: var(--text); }}
.controls {{ display: flex; align-items: center; gap: 8px; }}
.segmented {{
  display: inline-flex; background: var(--surface-alt); padding: 2px; border-radius: 9px; border: 1px solid var(--border);
}}
.segmented button, .theme-btn {{
  border: 0; background: transparent; color: var(--muted); font-size: 12px; font-weight: 600;
  padding: 5px 10px; border-radius: 7px; cursor: pointer;
}}
.segmented button.active {{ background: var(--surface); color: var(--accent); box-shadow: 0 1px 2px rgba(0,0,0,0.08); }}
.theme-btn {{ background: var(--surface-alt); border: 1px solid var(--border); color: var(--text); }}
header.hero {{
  background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius);
  padding: 28px; margin-bottom: 20px;
}}
.eyebrow {{ font-size: 13px; font-weight: 600; color: var(--accent); margin-bottom: 6px; }}
h1 {{ margin: 0 0 12px; font-size: 26px; line-height: 1.28; letter-spacing: -0.02em; }}
.meta-row {{ display: flex; flex-wrap: wrap; gap: 8px; align-items: center; color: var(--muted); font-size: 13px; }}
.pill {{ background: var(--surface-alt); border: 1px solid var(--border); padding: 2px 10px; border-radius: 999px; font-size: 12px; color: var(--text); }}
.source-link {{ color: var(--accent); text-decoration: none; font-weight: 600; margin-left: auto; }}
.card {{
  background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius);
  padding: 24px 28px; margin-bottom: 18px;
}}
.card h2 {{ margin: 0 0 16px; font-size: 18px; letter-spacing: -0.01em; }}
.zh-block {{
  background: var(--purple-bg); border-left: 3px solid var(--purple-border); color: var(--purple-text);
  padding: 10px 14px; border-radius: 8px; margin-top: 8px; font-size: 14.5px;
}}
.zh-compact {{ padding: 7px 11px; margin-top: 6px; font-size: 14px; }}
.zh-title {{ margin: 6px 0 10px; font-weight: 600; }}
.takeaway-list {{ padding-left: 20px; margin: 0; }}
.takeaway-list li {{ margin-bottom: 12px; }}
.qa-item {{ margin-bottom: 18px; padding-bottom: 16px; border-bottom: 1px solid var(--border); }}
.qa-item:last-child {{ border-bottom: 0; margin-bottom: 0; padding-bottom: 0; }}
.qa-q {{ font-weight: 650; font-size: 15.5px; }}
.qa-a {{ margin: 8px 0 0; padding: 10px 14px; border-left: 3px solid var(--border); background: var(--surface-alt); border-radius: 8px; }}
.kw-table {{ width: 100%; border-collapse: collapse; font-size: 14.5px; }}
.kw-table th, .kw-table td {{ text-align: left; vertical-align: top; padding: 10px 12px; border-bottom: 1px solid var(--border); }}
.kw-table th {{ width: 26%; font-weight: 650; }}
.kw-zh {{ color: var(--accent); font-size: 13px; margin-top: 2px; font-weight: 500; }}
.highlight-card {{
  background: var(--surface-alt); border: 1px solid var(--border); border-radius: 10px;
  padding: 14px 16px; margin-bottom: 12px;
}}
.hl-meta {{ display: flex; gap: 8px; align-items: center; margin-bottom: 6px; }}
.hl-text {{ font-size: 15.5px; font-weight: 500; }}
.ts-pill {{
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px;
  background: var(--purple-bg); color: var(--accent); padding: 2px 8px; border-radius: 6px; font-weight: 600;
}}
.spk-tag {{ font-size: 12px; color: var(--muted); font-weight: 600; }}
details.mm-part {{
  border: 1px solid var(--border); border-radius: 10px; padding: 10px 14px; margin-bottom: 10px; background: var(--surface-alt);
}}
details.mm-part > summary {{ cursor: pointer; font-weight: 700; font-size: 15px; }}
.mm-children {{ padding: 8px 0 2px 14px; }}
details.mm-chapter {{ margin-top: 8px; }}
details.mm-chapter > summary {{ cursor: pointer; font-weight: 600; font-size: 14.5px; }}
details.mm-chapter ul {{ margin: 6px 0 4px; padding-left: 20px; }}
.mm-zh {{ color: var(--accent); font-weight: 500; font-size: 13.5px; margin-left: 6px; }}
.chapter {{ padding-top: 16px; margin-top: 16px; border-top: 1px solid var(--border); }}
.chapter:first-of-type {{ border-top: 0; margin-top: 0; padding-top: 0; }}
.ch-head {{ display: flex; align-items: center; gap: 10px; }}
.ch-head h3 {{ margin: 0; font-size: 17px; }}
.ch-summary {{
  background: var(--surface-alt); border-radius: 10px; padding: 12px 14px; margin: 10px 0 14px; font-size: 14.5px;
}}
.turn {{ margin-bottom: 14px; }}
.turn-head {{ display: flex; align-items: center; gap: 8px; margin-bottom: 4px; }}
.turn-spk {{ font-weight: 700; font-size: 14px; }}
html[data-lang-mode="orig"] .zh-block,
html[data-lang-mode="orig"] .kw-zh,
html[data-lang-mode="orig"] .mm-zh {{ display: none; }}
html[data-lang-mode="zh"] .en-text {{ display: none; }}
footer {{ text-align: center; color: var(--muted); font-size: 12.5px; margin-top: 30px; }}
</style>
</head>
<body>
<div class="topbar">
  <div class="topbar-inner">
    <nav class="nav">
      <a href="#summary">Summary</a>
      <a href="#takeaways">Takeaways</a>
      <a href="#qa">Q&amp;A</a>
      <a href="#keywords">Keywords</a>
      <a href="#highlights">Highlights</a>
      <a href="#mindmap">Mindmap</a>
      <a href="#transcript">Transcript</a>
    </nav>
    <div class="controls">
      {lang_controls}
      <button type="button" class="theme-btn" id="themeToggle">Theme</button>
    </div>
  </div>
</div>
<main class="wrap">
  <header class="hero">
    <div class="eyebrow">{_esc(info["podcast"] or "PodLocal")}</div>
    <h1>{_esc(info["title"])}</h1>
    <div class="meta-row">
      <span class="pill">{_esc(info["source"])}</span>
      <span class="pill">{_esc(info["duration"])}</span>
      {f'<span class="pill">{_esc(info["published"][:10])}</span>' if info["published"] else ""}
      {speakers_pills}
      {source_link}
    </div>
  </header>
  {summary_html}
  {takeaways_html}
  {qas_html}
  {keywords_html}
  {highlights_html}
  {mindmap_html}
  {transcript_html}
  <footer>Generated locally by <a href="https://podlocal.madvincent.app" target="_blank" rel="noopener" style="color:inherit;">PodLocal</a> (MIT open-source) · Built by <a href="https://github.com/JinghaoZhao" target="_blank" rel="noopener" style="color:inherit;">Jinghao Zhao</a> (<a href="https://x.com/madvincent4" target="_blank" rel="noopener" style="color:inherit;">@madvincent4</a>)</footer>
</main>
<script>
(function() {{
  const root = document.documentElement;
  document.querySelectorAll('[data-lang]').forEach(btn => {{
    btn.addEventListener('click', () => {{
      root.setAttribute('data-lang-mode', btn.dataset.lang);
      document.querySelectorAll('[data-lang]').forEach(b => b.classList.toggle('active', b === btn));
    }});
  }});
  const themeBtn = document.getElementById('themeToggle');
  if (themeBtn) {{
    themeBtn.addEventListener('click', () => {{
      const cur = root.getAttribute('data-theme');
      const prefersDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
      const next = cur ? (cur === 'dark' ? 'light' : 'dark') : (prefersDark ? 'light' : 'dark');
      root.setAttribute('data-theme', next);
    }});
  }}
}})();
</script>
</body>
</html>
"""


# ---------------------------------------------------------------------------
# 4. Notion Markdown Wrapper
# ---------------------------------------------------------------------------


def export_notion_markdown(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Return full Podwise Notion-flavored Markdown string via `render_notion_md`."""
    full_md, _chunks, _bi = render_document_and_chunks(
        metadata,
        notes,
        fallback_transcript=list(fallback_transcript) if fallback_transcript else None,
    )
    return full_md + "\n"


# ---------------------------------------------------------------------------
# 5. Direct Notion REST API v2022-06-28 Exporter (stdlib urllib, <=100 blocks)
# ---------------------------------------------------------------------------


def _split_rich_text(
    text: str,
    *,
    bold: bool = False,
    underline: bool = False,
    color: str = "default",
    max_len: int = NOTION_MAX_RICH_TEXT_CHARS,
) -> List[Dict[str, Any]]:
    raw = str(text or "")
    if not raw:
        return []
    chunks = [raw[i : i + max_len] for i in range(0, len(raw), max_len)]
    annotations: Dict[str, Any] = {}
    if bold:
        annotations["bold"] = True
    if underline:
        annotations["underline"] = True
    if color and color != "default":
        annotations["color"] = color
    out: List[Dict[str, Any]] = []
    for chunk in chunks:
        obj: Dict[str, Any] = {"type": "text", "text": {"content": chunk}}
        if annotations:
            obj["annotations"] = dict(annotations)
        out.append(obj)
    return out


def _notion_paragraph(rich_text: List[Dict[str, Any]], *, color: str = "default") -> Dict[str, Any]:
    return {
        "object": "block",
        "type": "paragraph",
        "paragraph": {"rich_text": rich_text, "color": color},
    }


def _notion_heading(level: int, text: str, *, color: str = "default") -> Dict[str, Any]:
    key = f"heading_{level}"
    return {
        "object": "block",
        "type": key,
        key: {"rich_text": _split_rich_text(text), "color": color},
    }


def _notion_bullet(text: str, *, color: str = "default") -> Dict[str, Any]:
    return {
        "object": "block",
        "type": "bulleted_list_item",
        "bulleted_list_item": {"rich_text": _split_rich_text(text), "color": color},
    }


def _notion_quote(text: str, *, color: str = "default") -> Dict[str, Any]:
    return {
        "object": "block",
        "type": "quote",
        "quote": {"rich_text": _split_rich_text(text), "color": color},
    }


def _notion_callout(
    rich_text: List[Dict[str, Any]],
    *,
    emoji: str = "💡",
    color: str = "gray_background",
) -> Dict[str, Any]:
    return {
        "object": "block",
        "type": "callout",
        "callout": {
            "rich_text": rich_text,
            "icon": {"type": "emoji", "emoji": emoji},
            "color": color,
        },
    }


def build_notion_blocks(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> List[Dict[str, Any]]:
    """Build valid Notion REST API v2022-06-28 block objects for an episode."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    bilingual = bool(norm["is_bilingual"])
    blocks: List[Dict[str, Any]] = [
        {"object": "block", "type": "table_of_contents", "table_of_contents": {"color": "gray"}}
    ]

    # Summary
    if norm["summary"].get("text"):
        blocks.append(_notion_heading(2, "Summary"))
        for p in str(norm["summary"]["text"]).split("\n\n"):
            if p.strip():
                blocks.append(_notion_paragraph(_split_rich_text(p.strip())))
        if bilingual and norm["summary"].get("translation"):
            for p in str(norm["summary"]["translation"]).split("\n\n"):
                if p.strip():
                    blocks.append(
                        _notion_paragraph(_split_rich_text(p.strip()), color="purple_background")
                    )

    # Takeaways
    if norm["takeaways"]:
        blocks.append(_notion_heading(2, "Takeaways"))
        for item in norm["takeaways"]:
            blocks.append(_notion_bullet(item["text"]))
            if bilingual and item.get("translation"):
                blocks.append(_notion_bullet(item["translation"], color="purple_background"))

    # Q&A
    if norm["qas"]:
        blocks.append(_notion_heading(2, "Q&A"))
        for qa in norm["qas"]:
            blocks.append(_notion_paragraph(_split_rich_text(f"Q: {qa['question']}", bold=True)))
            if bilingual and qa.get("question_zh"):
                blocks.append(
                    _notion_paragraph(
                        _split_rich_text(f"Q: {qa['question_zh']}"),
                        color="purple_background",
                    )
                )
            blocks.append(_notion_quote(f"A: {qa['answer']}"))
            if bilingual and qa.get("answer_zh"):
                blocks.append(_notion_quote(f"A: {qa['answer_zh']}", color="purple_background"))

    # Keywords
    if norm["keywords"]:
        blocks.append(_notion_heading(2, "Keywords"))
        for kw in norm["keywords"]:
            rt = _split_rich_text(f"{kw['term']}: ", bold=True) + _split_rich_text(kw["description"])
            blocks.append({"object": "block", "type": "bulleted_list_item", "bulleted_list_item": {"rich_text": rt}})
            if bilingual and (kw.get("term_zh") or kw.get("description_zh")):
                label = kw.get("term_zh") or kw["term"]
                rt_zh = _split_rich_text(f"{label}: ", bold=True) + _split_rich_text(kw.get("description_zh") or "")
                blocks.append(
                    {
                        "object": "block",
                        "type": "bulleted_list_item",
                        "bulleted_list_item": {"rich_text": rt_zh, "color": "purple_background"},
                    }
                )

    # Highlights
    if norm["highlights"]:
        blocks.append(_notion_heading(2, "Highlights"))
        for hl in norm["highlights"]:
            rt = _split_rich_text(f"({hl['time']})\n", color="gray") + _split_rich_text(hl["text"])
            if bilingual and hl.get("translation"):
                rt += _split_rich_text(f"\n{hl['translation']}", color="purple_background")
            blocks.append(_notion_callout(rt, emoji="💡", color="gray_background"))

    # Mindmap (2-level toggles)
    if norm["mindmap"]:
        blocks.append(_notion_heading(2, "Mindmap"))
        for part in norm["mindmap"]:
            ch_toggles: List[Dict[str, Any]] = []
            for ch in (part.get("chapters") or [])[:95]:
                bullet_children = [_notion_bullet(b["text"]) for b in (ch.get("bullets") or [])[:95]]
                ch_title = ch["title"]
                if bilingual and ch.get("title_zh"):
                    ch_title = f"{ch_title} / {ch['title_zh']}"
                ch_toggles.append(
                    {
                        "object": "block",
                        "type": "toggle",
                        "toggle": {
                            "rich_text": _split_rich_text(ch_title),
                            "children": bullet_children,
                        },
                    }
                )
            p_title = part["title"]
            if bilingual and part.get("title_zh"):
                p_title = f"{p_title} / {part['title_zh']}"
            blocks.append(
                {
                    "object": "block",
                    "type": "toggle",
                    "toggle": {
                        "rich_text": _split_rich_text(p_title),
                        "children": ch_toggles,
                    },
                }
            )

    # Transcript
    if norm["chapters"]:
        blocks.append(_notion_heading(2, "Transcript"))
        for idx, ch in enumerate(norm["chapters"]):
            if idx > 0:
                blocks.append({"object": "block", "type": "divider", "divider": {}})
            blocks.append(_notion_heading(3, ch["title"]))
            if bilingual and ch.get("title_zh"):
                blocks.append(_notion_heading(3, ch["title_zh"], color="purple_background"))
            if ch.get("summary") or (bilingual and ch.get("summary_zh")):
                rt = _split_rich_text(f"({ch['time']})\n", color="gray") + _split_rich_text(ch.get("summary") or "")
                if bilingual and ch.get("summary_zh"):
                    rt += _split_rich_text(f"\n{ch['summary_zh']}", color="purple_background")
                blocks.append(_notion_callout(rt, emoji="📝", color="default"))
            for turn in ch.get("turns") or []:
                rt = (
                    _split_rich_text(f"{turn['speaker']}:\n", bold=True, underline=True)
                    + _split_rich_text(turn["text"])
                )
                blocks.append(_notion_paragraph(rt))
                if bilingual and turn.get("translation"):
                    blocks.append(
                        _notion_paragraph(
                            _split_rich_text(turn["translation"]),
                            color="purple_background",
                        )
                    )

    return blocks


def chunk_notion_blocks(
    blocks: Sequence[Dict[str, Any]],
    *,
    max_blocks: int = NOTION_MAX_BLOCKS_PER_REQUEST,
) -> List[List[Dict[str, Any]]]:
    """Chunk Notion blocks into batches of at most `max_blocks` (Notion API hard limit = 100)."""
    limit = max(1, min(int(max_blocks), NOTION_MAX_BLOCKS_PER_REQUEST))
    return [list(blocks[i : i + limit]) for i in range(0, len(blocks), limit)] or [[]]


def _notion_request(
    method: str,
    endpoint: str,
    token: str,
    payload: Dict[str, Any],
    timeout: int = 60,
) -> Dict[str, Any]:
    url = f"{NOTION_API_BASE}{endpoint}"
    headers = {
        "Authorization": f"Bearer {token}",
        "Notion-Version": NOTION_API_VERSION,
        "Content-Type": "application/json",
        "Accept": "application/json",
    }
    req = Request(
        url,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        headers=headers,
        method=method,
    )
    try:
        with urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8", errors="replace"))
    except HTTPError as exc:
        body = ""
        try:
            body = exc.read().decode("utf-8", errors="replace")[:500]
        except OSError:
            pass
        raise RuntimeError(f"Notion API {method} {endpoint} failed (HTTP {exc.code}): {body or exc.reason}") from exc
    except (URLError, OSError) as exc:
        raise RuntimeError(f"Notion API connection error on {method} {endpoint}: {exc}") from exc


def export_notion_rest_api(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    token: Optional[str] = None,
    database_id: Optional[str] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
    request_fn: Optional[Any] = None,
) -> Dict[str, Any]:
    """Create a Notion page directly via Notion REST API v2022-06-28 (<=100 blocks/request)."""
    eff_token = (token or os.environ.get("NOTION_TOKEN") or "").strip()
    eff_db = (database_id or os.environ.get("NOTION_DATABASE_ID") or "").strip()
    if not eff_token or not eff_db:
        raise ValueError(
            "Notion REST API export requires NOTION_TOKEN and NOTION_DATABASE_ID "
            "(pass `token=`/`database_id=` or set environment variables `NOTION_TOKEN` & `NOTION_DATABASE_ID`)."
        )

    info = _extract_meta_fields(metadata, notes)
    blocks = build_notion_blocks(metadata, notes, fallback_transcript=fallback_transcript)
    batches = chunk_notion_blocks(blocks, max_blocks=NOTION_MAX_BLOCKS_PER_REQUEST)

    properties: Dict[str, Any] = {
        "Episode": {"title": _split_rich_text(info["title"])},
    }
    if info["podcast"]:
        properties["Podcast"] = {"rich_text": _split_rich_text(info["podcast"])}
    if info["url"].startswith(("http://", "https://")):
        properties["Link"] = {"url": info["url"]}
    if info["published"]:
        properties["Publish Time"] = {"date": {"start": info["published"]}}

    create_payload: Dict[str, Any] = {
        "parent": {"database_id": eff_db},
        "properties": properties,
        "children": batches[0],
    }
    if info["cover_url"].startswith(("http://", "https://")):
        create_payload["icon"] = {"type": "external", "external": {"url": info["cover_url"]}}

    sender = request_fn or _notion_request
    created = sender("POST", "/pages", eff_token, create_payload)
    page_id = str(created.get("id") or "")
    page_url = str(created.get("url") or "")

    requests_made = 1
    for batch in batches[1:]:
        if not batch:
            continue
        sender("PATCH", f"/blocks/{page_id}/children", eff_token, {"children": batch})
        requests_made += 1

    return {
        "page_id": page_id,
        "url": page_url,
        "total_blocks": len(blocks),
        "batches": len(batches),
        "requests": requests_made,
    }


# ---------------------------------------------------------------------------
# 6. Universal Clean Markdown Exporter (Bear, Apple Notes, Craft, Capacities, Joplin)
# ---------------------------------------------------------------------------


def export_clean_markdown(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    out_path: Optional[Union[Path, str]] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Render pure GitHub-Flavored Markdown (zero YAML, zero callouts, zero wikilinks, zero HTML)."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])
    target_lang_code = norm.get("target_language") or ("zh" if bilingual else None)
    target_lang_label = (
        get_target_language_info(target_lang_code)["native_label"] if bilingual else ""
    )

    sections: List[str] = []

    # Header & clean metadata line
    header_lines: List[str] = [f"# {info['title']}"]
    meta_bits: List[str] = []
    if info["podcast"]:
        meta_bits.append(f"**Podcast:** {info['podcast']}")
    if info["published"]:
        meta_bits.append(f"**Published:** {info['published'][:10]}")
    if info["duration"]:
        meta_bits.append(f"**Duration:** {info['duration']}")
    if info["speakers"]:
        meta_bits.append(f"**Speakers:** {', '.join(info['speakers'])}")
    if info["url"].startswith(("http://", "https://")):
        meta_bits.append(f"**Source:** [Original Episode]({info['url']})")
    if meta_bits:
        header_lines.append(" | ".join(meta_bits))
    sections.append("\n\n".join(header_lines))

    # Summary
    summary = norm.get("summary") or {}
    if summary.get("text"):
        sum_blocks = ["## Summary", str(summary["text"]).strip()]
        if bilingual and summary.get("translation"):
            sum_blocks.append(f"*{str(summary['translation']).strip()}*")
        sections.append("\n\n".join(sum_blocks))

    # Takeaways
    takeaways = norm.get("takeaways") or []
    if takeaways:
        tw_lines = ["## Key Takeaways", ""]
        for item in takeaways:
            tw_lines.append(f"- {item['text']}")
            if bilingual and item.get("translation"):
                tw_lines.append(f"  - *{item['translation']}*")
        sections.append("\n".join(tw_lines))

    # Q&A
    qas = norm.get("qas") or []
    if qas:
        qa_blocks = ["## Q&A"]
        for idx, qa in enumerate(qas, start=1):
            parts = [f"### Q{idx}: {qa['question']}"]
            if bilingual and qa.get("question_zh"):
                parts.append(f"*{qa['question_zh']}*")
            parts.append(qa["answer"])
            if bilingual and qa.get("answer_zh"):
                parts.append(f"*{qa['answer_zh']}*")
            qa_blocks.append("\n\n".join(parts))
        sections.append("\n\n".join(qa_blocks))

    # Keywords (standard GFM table, no wikilinks)
    keywords = norm.get("keywords") or []
    if keywords:
        if bilingual:
            tbl = ["## Keywords", "", f"| Term | {target_lang_label} | Description |", "| --- | --- | --- |"]
            for kw in keywords:
                desc = _md_table_cell(kw.get("description") or "")
                if kw.get("description_zh"):
                    desc += f" — *{_md_table_cell(kw['description_zh'])}*"
                tbl.append(
                    f"| **{_md_table_cell(kw['term'])}** | {_md_table_cell(kw.get('term_zh') or '')} | {desc} |"
                )
        else:
            tbl = ["## Keywords", "", "| Term | Description |", "| --- | --- |"]
            for kw in keywords:
                tbl.append(f"| **{_md_table_cell(kw['term'])}** | {_md_table_cell(kw.get('description') or '')} |")
        sections.append("\n".join(tbl))

    # Highlights
    highlights = norm.get("highlights") or []
    if highlights:
        hl_blocks = ["## Highlights"]
        for hl in highlights:
            spk = f" — {hl['speaker']}" if hl.get("speaker") else ""
            block = f"> “{hl['text']}” (`{hl['time']}`{spk})"
            if bilingual and hl.get("translation"):
                block += f"\n>\n> *{hl['translation']}*"
            hl_blocks.append(block)
        sections.append("\n\n".join(hl_blocks))

    # Mentioned Books, Papers & Tools (Clean GFM, no wikilinks)
    resources = norm.get("resources") or []
    if resources:
        res_lines = ["## Mentioned Books, Papers & Tools", ""]
        for res in resources:
            cat = str(res.get("category") or "Link").strip()
            title_part = f"[{res['title']}]({res['url']})" if res.get("url") else f"**{res['title']}**"
            ts_part = f" (`{res['time']}`)" if res.get("time") else ""
            ctx_part = f" — {res['context']}" if res.get("context") else ""
            res_lines.append(f"- **{cat}:** {title_part}{ts_part}{ctx_part}")
        sections.append("\n".join(res_lines))

    # Mindmap
    mindmap = norm.get("mindmap") or []
    if mindmap:
        mm_lines = ["## Mindmap", ""]
        for part in mindmap:
            p_lbl = f"**{part['title']}**"
            if bilingual and part.get("title_zh"):
                p_lbl += f" — *{part['title_zh']}*"
            mm_lines.append(f"- {p_lbl}")
            for ch in part.get("chapters") or []:
                c_lbl = f"**{ch['title']}**"
                if bilingual and ch.get("title_zh"):
                    c_lbl += f" — *{ch['title_zh']}*"
                mm_lines.append(f"  - {c_lbl}")
                for b in ch.get("bullets") or []:
                    b_line = b["text"]
                    if bilingual and b.get("translation"):
                        b_line += f" — *{b['translation']}*"
                    mm_lines.append(f"    - {b_line}")
        sections.append("\n".join(mm_lines))

    # Transcript
    chapters = norm.get("chapters") or []
    if chapters:
        tr_blocks = ["## Transcript"]
        for ch in chapters:
            heading = f"### {ch['title']} ({ch['time']})"
            if bilingual and ch.get("title_zh"):
                heading += f"\n*{ch['title_zh']}*"
            tr_blocks.append(heading)
            if ch.get("summary"):
                ch_sum = ch["summary"]
                if bilingual and ch.get("summary_zh"):
                    ch_sum += f"\n\n*{ch['summary_zh']}*"
                tr_blocks.append(ch_sum)
            for t in ch.get("turns") or []:
                line = f"**[{t['time']}] {t['speaker']}:** {t['text']}"
                if bilingual and t.get("translation"):
                    line += f"\n\n*{t['translation']}*"
                tr_blocks.append(line)
        sections.append("\n\n".join(tr_blocks))

    rendered = "\n\n".join(s for s in sections if s).strip() + "\n"
    if out_path is not None:
        dest = Path(out_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(rendered, encoding="utf-8")
    return rendered


# ---------------------------------------------------------------------------
# 7. Logseq Outliner Markdown Exporter (`logseq.md`)
# ---------------------------------------------------------------------------


def _single_line(text: Any) -> str:
    return re.sub(r"\s+", " ", str(text or "")).strip()


def export_logseq(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    out_path: Optional[Union[Path, str]] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Render Logseq-native page properties (`property:: value`) + nested `- ` outliner blocks."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])
    target_lang_code = norm.get("target_language") or ("zh" if bilingual else None)

    props: List[str] = [
        "type:: [[Podcast]]",
        f"title:: {_single_line(info['title'])}",
    ]
    if info["podcast"]:
        props.append(f"podcast:: [[{_single_line(info['podcast'])}]]")
    if info["url"]:
        props.append(f"url:: {info['url']}")
    if info["published"]:
        props.append(f"published:: {info['published'][:10]}")
    if info["duration"]:
        props.append(f"duration:: {info['duration']}")
    if info["speakers"]:
        props.append("speakers:: " + ", ".join(f"[[{_single_line(s)}]]" for s in info["speakers"]))
    if bilingual and target_lang_code:
        props.append(f"target-language:: {target_lang_code}")
    tags = ["#podcast", "#podlocal"]
    plat_tag = _TAG_SANITIZE_RE.sub("-", info["source"].lower()).strip("-")
    if plat_tag:
        tags.append(f"#{plat_tag}")
    props.append("tags:: " + ", ".join(tags))

    lines: List[str] = [*props, ""]

    # Summary
    summary = norm.get("summary") or {}
    if summary.get("text"):
        lines.append("- ## Summary")
        for para in str(summary["text"]).split("\n\n"):
            p = _single_line(para)
            if p:
                lines.append(f"  - {p}")
        if bilingual and summary.get("translation"):
            for para in str(summary["translation"]).split("\n\n"):
                p = _single_line(para)
                if p:
                    lines.append(f"    - *{p}*")

    # Takeaways
    if norm.get("takeaways"):
        lines.append("- ## Key Takeaways")
        for item in norm["takeaways"]:
            lines.append(f"  - {_single_line(item['text'])}")
            if bilingual and item.get("translation"):
                lines.append(f"    - *{_single_line(item['translation'])}*")

    # Q&A
    if norm.get("qas"):
        lines.append("- ## Q&A")
        for qa in norm["qas"]:
            lines.append(f"  - **Q:** {_single_line(qa['question'])}")
            if bilingual and qa.get("question_zh"):
                lines.append(f"    - *{_single_line(qa['question_zh'])}*")
            lines.append(f"    - {_single_line(qa['answer'])}")
            if bilingual and qa.get("answer_zh"):
                lines.append(f"      - *{_single_line(qa['answer_zh'])}*")

    # Keywords
    if norm.get("keywords"):
        lines.append("- ## Keywords")
        for kw in norm["keywords"]:
            term_part = f"[[{_single_line(kw['term'])}]]"
            if bilingual and kw.get("term_zh"):
                term_part += f" ({_single_line(kw['term_zh'])})"
            lines.append(f"  - {term_part} — {_single_line(kw.get('description') or '')}")
            if bilingual and kw.get("description_zh"):
                lines.append(f"    - *{_single_line(kw['description_zh'])}*")

    # Highlights
    if norm.get("highlights"):
        lines.append("- ## Highlights")
        for hl in norm["highlights"]:
            spk = f" **{_single_line(hl['speaker'])}**:" if hl.get("speaker") else ""
            lines.append(f"  - `{hl['time']}`{spk} {_single_line(hl['text'])}")
            if bilingual and hl.get("translation"):
                lines.append(f"    - *{_single_line(hl['translation'])}*")

    # Mentioned Books, Papers & Tools
    if norm.get("resources"):
        lines.append("- ## Mentioned Books, Papers & Tools")
        for res in norm["resources"]:
            cat = _single_line(res.get("category") or "Link")
            ts_part = f" `{res['time']}`" if res.get("time") else ""
            ctx_part = f" — {_single_line(res['context'])}" if res.get("context") else ""
            url_part = f" ({res['url']})" if res.get("url") else ""
            lines.append(f"  - **{cat}:** [[{_single_line(res['title'])}]]{ts_part}{ctx_part}{url_part}")

    # Mindmap
    if norm.get("mindmap"):
        lines.append("- ## Mindmap")
        for part in norm["mindmap"]:
            p_lbl = _single_line(part["title"])
            if bilingual and part.get("title_zh"):
                p_lbl += f" — *{_single_line(part['title_zh'])}*"
            lines.append(f"  - {p_lbl}")
            for ch in part.get("chapters") or []:
                c_lbl = _single_line(ch["title"])
                if bilingual and ch.get("title_zh"):
                    c_lbl += f" — *{_single_line(ch['title_zh'])}*"
                lines.append(f"    - {c_lbl}")
                for b in ch.get("bullets") or []:
                    b_lbl = _single_line(b["text"])
                    if bilingual and b.get("translation"):
                        b_lbl += f" — *{_single_line(b['translation'])}*"
                    lines.append(f"      - {b_lbl}")

    # Transcript (folded by default in Logseq!)
    if norm.get("chapters"):
        lines.append("- ## Transcript")
        lines.append("  collapsed:: true")
        for ch in norm["chapters"]:
            c_head = f"### {_single_line(ch['title'])} (`{ch['time']}`)"
            if bilingual and ch.get("title_zh"):
                c_head += f" — *{_single_line(ch['title_zh'])}*"
            lines.append(f"  - {c_head}")
            if ch.get("summary"):
                lines.append(f"    - *Summary:* {_single_line(ch['summary'])}")
            for t in ch.get("turns") or []:
                lines.append(f"    - `{t['time']}` **{_single_line(t['speaker'])}**: {_single_line(t['text'])}")
                if bilingual and t.get("translation"):
                    lines.append(f"      - *{_single_line(t['translation'])}*")

    rendered = "\n".join(lines).rstrip() + "\n"
    if out_path is not None:
        dest = Path(out_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(rendered, encoding="utf-8")
    return rendered


# ---------------------------------------------------------------------------
# 8. Anki Flashcards TSV Exporter (`anki_flashcards.tsv`)
# ---------------------------------------------------------------------------


def _anki_sanitize_field(html_text: str) -> str:
    return html_text.replace("\t", " ").replace("\r\n", "<br>").replace("\n", "<br>").strip()


def _anki_slug(text: str) -> str:
    cleaned = re.sub(r"[^0-9A-Za-z_-]+", "_", str(text or "").strip().lower()).strip("_")
    return cleaned[:40] or "podcast"


def export_anki_tsv(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    out_path: Optional[Union[Path, str]] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Export Anki 2.1.54+ self-describing UTF-8 TSV flashcards (Glossary + Q&As + Bilingual Highlights)."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])
    target_lang = norm.get("target_language") or ("zh" if bilingual else None)

    show_name = _single_line(info["podcast"] or info["title"] or "Podcast").replace("::", "-")
    show_slug = _anki_slug(show_name)

    lines: List[str] = [
        "#separator:tab",
        "#html:true",
        "#tags column:3",
        f"#deck:PodLocal::{show_name}",
    ]

    # 1. Glossary / Keywords cards
    for kw in norm.get("keywords") or []:
        term = _esc(kw["term"])
        front = f"<b>{term}</b><br><small>Podcast: {_esc(show_name)}</small>"
        back_parts = [_nl2br(kw.get("description") or "")]
        if bilingual and kw.get("term_zh"):
            back_parts.insert(0, f"<b>{_esc(kw['term_zh'])}</b>")
        if bilingual and kw.get("description_zh"):
            back_parts.append(f"<i>{_nl2br(kw['description_zh'])}</i>")
        back = "<br>".join(p for p in back_parts if p)
        tags = f"podlocal glossary {show_slug}"
        lines.append(f"{_anki_sanitize_field(front)}\t{_anki_sanitize_field(back)}\t{tags}")

    # 2. Q&A cards
    for qa in norm.get("qas") or []:
        q_front = f"<b>Q:</b> {_nl2br(qa['question'])}"
        if bilingual and qa.get("question_zh"):
            q_front += f"<br><small>{_nl2br(qa['question_zh'])}</small>"
        a_back = _nl2br(qa["answer"])
        if bilingual and qa.get("answer_zh"):
            a_back += f"<br><br><i>{_nl2br(qa['answer_zh'])}</i>"
        tags = f"podlocal qa {show_slug}"
        lines.append(f"{_anki_sanitize_field(q_front)}\t{_anki_sanitize_field(a_back)}\t{tags}")

    # 3. Bilingual Highlights (language-learning recall cards)
    for hl in norm.get("highlights") or []:
        if not (bilingual and hl.get("translation")):
            continue
        spk = f" — {_esc(hl['speaker'])}" if hl.get("speaker") else ""
        front = f"{_nl2br(hl['text'])}<br><small>[{_esc(hl['time'])}{spk}]</small>"
        back = f"{_nl2br(hl['translation'])}<br><small>{_esc(info['title'])}</small>"
        lang_tag = _anki_slug(target_lang or "bilingual")
        tags = f"podlocal highlight bilingual {lang_tag} {show_slug}"
        lines.append(f"{_anki_sanitize_field(front)}\t{_anki_sanitize_field(back)}\t{tags}")

    rendered = "\n".join(lines) + "\n"
    if out_path is not None:
        dest = Path(out_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(rendered, encoding="utf-8")
    return rendered


# ---------------------------------------------------------------------------
# 9. Tana Paste Exporter (`tana_paste.txt`)
# ---------------------------------------------------------------------------


def export_tana(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    out_path: Optional[Union[Path, str]] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Export Tana Paste (`%%tana%%`) format with `#podcast` supertag and nested fields."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])

    lines: List[str] = [
        "%%tana%%",
        f"- {_single_line(info['title'])} #podcast",
    ]
    if info["podcast"]:
        lines.append(f"  - Podcast:: [[{_single_line(info['podcast'])}]]")
    if info["url"]:
        lines.append(f"  - URL:: {info['url']}")
    if info["published"]:
        lines.append(f"  - Published:: {info['published'][:10]}")
    if info["duration"]:
        lines.append(f"  - Duration:: {info['duration']}")
    if info["speakers"]:
        lines.append("  - Speakers::")
        for spk in info["speakers"]:
            lines.append(f"    - [[{_single_line(spk)}]]")

    summary = norm.get("summary") or {}
    if summary.get("text"):
        lines.append(f"  - Summary:: {_single_line(summary['text'])}")
        if bilingual and summary.get("translation"):
            lines.append(f"    - {_single_line(summary['translation'])}")

    if norm.get("takeaways"):
        lines.append("  - Key Takeaways")
        for item in norm["takeaways"]:
            lines.append(f"    - {_single_line(item['text'])}")
            if bilingual and item.get("translation"):
                lines.append(f"      - {_single_line(item['translation'])}")

    if norm.get("qas"):
        lines.append("  - Q&A")
        for qa in norm["qas"]:
            lines.append(f"    - {_single_line(qa['question'])}")
            if bilingual and qa.get("question_zh"):
                lines.append(f"      - {_single_line(qa['question_zh'])}")
            lines.append(f"      - {_single_line(qa['answer'])}")
            if bilingual and qa.get("answer_zh"):
                lines.append(f"        - {_single_line(qa['answer_zh'])}")

    if norm.get("keywords"):
        lines.append("  - Keywords")
        for kw in norm["keywords"]:
            term_part = f"[[{_single_line(kw['term'])}]]"
            if bilingual and kw.get("term_zh"):
                term_part += f" ({_single_line(kw['term_zh'])})"
            lines.append(f"    - {term_part} — {_single_line(kw.get('description') or '')}")

    if norm.get("highlights"):
        lines.append("  - Highlights")
        for hl in norm["highlights"]:
            spk = f"{_single_line(hl['speaker'])}: " if hl.get("speaker") else ""
            lines.append(f"    - [{hl['time']}] {spk}{_single_line(hl['text'])}")
            if bilingual and hl.get("translation"):
                lines.append(f"      - {_single_line(hl['translation'])}")

    if norm.get("mindmap"):
        lines.append("  - Mindmap")
        for part in norm["mindmap"]:
            lines.append(f"    - {_single_line(part['title'])}")
            for ch in part.get("chapters") or []:
                lines.append(f"      - {_single_line(ch['title'])}")
                for b in ch.get("bullets") or []:
                    lines.append(f"        - {_single_line(b['text'])}")

    if norm.get("chapters"):
        lines.append("  - Transcript")
        for ch in norm["chapters"]:
            lines.append(f"    - {_single_line(ch['title'])} [{ch['time']}]")
            for t in ch.get("turns") or []:
                lines.append(f"      - [{t['time']}] {_single_line(t['speaker'])}: {_single_line(t['text'])}")
                if bilingual and t.get("translation"):
                    lines.append(f"        - {_single_line(t['translation'])}")

    rendered = "\n".join(lines) + "\n"
    if out_path is not None:
        dest = Path(out_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(rendered, encoding="utf-8")
    return rendered


# ---------------------------------------------------------------------------
# 10. Readwise CSV & Direct Readwise API v2 Exporters
# ---------------------------------------------------------------------------

READWISE_API_URL = "https://readwise.io/api/v2/highlights/"
READWISE_MAX_HIGHLIGHTS_PER_BATCH = 100
READWISE_MAX_TEXT_CHARS = 8191
READWISE_MAX_TITLE_CHARS = 511
READWISE_MAX_AUTHOR_CHARS = 1024


def build_readwise_highlights(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> List[Dict[str, Any]]:
    """Build structured Readwise v2 highlight records for Summary, Highlights, and Takeaways."""
    norm = normalize_notes_for_ui(notes, metadata=metadata, fallback_transcript=fallback_transcript)
    info = _extract_meta_fields(metadata, norm)
    bilingual = bool(norm["is_bilingual"])

    title_str = (
        f"{info['title']} — {info['podcast']}" if info["podcast"] else info["title"]
    )[:READWISE_MAX_TITLE_CHARS]
    author_str = (
        info["podcast"] or ", ".join(info["speakers"]) or "PodLocal"
    )[:READWISE_MAX_AUTHOR_CHARS]
    source_url = info["url"] if info["url"].startswith(("http://", "https://")) else ""
    image_url = info["cover_url"] if info["cover_url"].startswith(("http://", "https://")) else ""

    records: List[Dict[str, Any]] = []
    order_idx = 1

    def _make_record(
        text: str,
        note: str,
        location: int,
        location_type: str,
    ) -> Dict[str, Any]:
        rec: Dict[str, Any] = {
            "text": text[:READWISE_MAX_TEXT_CHARS],
            "title": title_str,
            "author": author_str,
            "source_type": "podlocal",
            "category": "podcasts",
            "note": note[:READWISE_MAX_TEXT_CHARS],
            "location": int(location),
            "location_type": location_type,
        }
        if source_url:
            rec["source_url"] = source_url
            if location_type == "time_offset" and location > 0:
                rec["highlight_url"] = f"{source_url}#t={int(location)}"
        if image_url:
            rec["image_url"] = image_url
        return rec

    # 1. Summary
    summary = norm.get("summary") or {}
    if summary.get("text"):
        txt = str(summary["text"]).strip()
        if bilingual and summary.get("translation"):
            txt += f"\n\n{str(summary['translation']).strip()}"
        records.append(_make_record(txt, ".summary", order_idx, "order"))
        order_idx += 1

    # 2. Timestamped Highlights
    for hl in norm.get("highlights") or []:
        txt = str(hl["text"]).strip()
        if bilingual and hl.get("translation"):
            txt += f"\n{str(hl['translation']).strip()}"
        secs = max(0, int(round(float(hl.get("start") or 0.0))))
        spk = str(hl.get("speaker") or "").strip()
        note = f"Speaker: {spk} ({hl['time']})" if spk else f"Highlight ({hl['time']})"
        records.append(_make_record(txt, note, secs, "time_offset"))

    # 3. Key Takeaways
    for item in norm.get("takeaways") or []:
        txt = str(item["text"]).strip()
        if bilingual and item.get("translation"):
            txt += f"\n{str(item['translation']).strip()}"
        records.append(_make_record(txt, "Key Takeaway", order_idx, "order"))
        order_idx += 1

    return records


def export_readwise_csv(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    out_path: Optional[Union[Path, str]] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
) -> str:
    """Export official Readwise CSV (`Highlight,Title,Author,URL,Note,Location,Location Type`)."""
    records = build_readwise_highlights(metadata, notes, fallback_transcript=fallback_transcript)
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(["Highlight", "Title", "Author", "URL", "Note", "Location", "Location Type"])
    for rec in records:
        writer.writerow(
            [
                rec["text"],
                rec["title"],
                rec["author"],
                rec.get("source_url", ""),
                rec.get("note", ""),
                rec["location"],
                rec["location_type"],
            ]
        )
    rendered = buf.getvalue()
    if out_path is not None:
        dest = Path(out_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(rendered, encoding="utf-8")
    return rendered


def _readwise_post(token: str, payload: Dict[str, Any], timeout: int = 30) -> Dict[str, Any]:
    req = Request(
        READWISE_API_URL,
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        headers={
            "Authorization": f"Token {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    try:
        with urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            parsed = json.loads(raw) if raw.strip() else {}
            return parsed if isinstance(parsed, dict) else {"results": parsed}
    except HTTPError as exc:
        body = ""
        try:
            body = exc.read().decode("utf-8", errors="replace")[:400]
        except OSError:
            pass
        raise RuntimeError(f"Readwise API failed (HTTP {exc.code}): {body or exc.reason}") from exc
    except (URLError, OSError) as exc:
        raise RuntimeError(f"Readwise API connection error: {exc}") from exc


def export_readwise_api(
    metadata: Dict[str, Any],
    notes: Dict[str, Any],
    token: Optional[str] = None,
    *,
    fallback_transcript: Optional[Sequence[Dict[str, Any]]] = None,
    request_fn: Optional[Any] = None,
) -> Dict[str, Any]:
    """Push episode summary, highlights, and takeaways to Readwise API v2 (`<=100` per batch)."""
    eff_token = (token or os.environ.get("READWISE_TOKEN") or "").strip()
    if not eff_token:
        raise ValueError(
            "Readwise API export requires a Readwise access token "
            "(pass `token=` / `--readwise-token` or set `READWISE_TOKEN` env var; "
            "get yours at https://readwise.io/access_token)."
        )

    records = build_readwise_highlights(metadata, notes, fallback_transcript=fallback_transcript)
    if not records:
        return {"total_highlights": 0, "batches": 0, "requests": 0}

    sender = request_fn or _readwise_post
    batches = [
        records[i : i + READWISE_MAX_HIGHLIGHTS_PER_BATCH]
        for i in range(0, len(records), READWISE_MAX_HIGHLIGHTS_PER_BATCH)
    ]
    responses: List[Any] = []
    for batch in batches:
        responses.append(sender(eff_token, {"highlights": batch}))

    return {
        "total_highlights": len(records),
        "batches": len(batches),
        "requests": len(batches),
        "responses": responses,
    }
