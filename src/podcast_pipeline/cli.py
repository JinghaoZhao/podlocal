"""Unified CLI for PodLocal (`podlocal` / `podcast-notes` / `python -m podcast_pipeline`).

All subcommands use lazy imports so lightweight commands (`ui`, `export`,
`synthesize`, `ingest`, `--help`) start instantaneously without importing MLX.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import sys
from typing import Any, Dict, List, Optional, Sequence

__version__ = "0.6.1"

DEFAULT_EPISODES_DIR = "episodes"
SUPPORTED_TARGET_LANG_CHOICES = ("none", "zh", "en", "ja", "ko", "es", "fr", "de", "pt")
SUPPORTED_EXPORT_FORMATS = (
    "obsidian",
    "notion-md",
    "srt",
    "vtt",
    "html",
    "markdown",
    "logseq",
    "anki",
    "readwise-csv",
    "readwise-api",
    "tana",
    "notion-api",
)
ALL_FILE_EXPORT_FORMATS = ("obsidian", "notion-md", "srt", "vtt", "html")
ALL_PKM_FILE_EXPORT_FORMATS = (
    "obsidian",
    "notion-md",
    "srt",
    "vtt",
    "html",
    "markdown",
    "logseq",
    "anki",
    "readwise-csv",
    "tana",
)

_FORMAT_ALIASES = {
    "obsidian": "obsidian",
    "markdown": "markdown",
    "md": "markdown",
    "clean-md": "markdown",
    "notion-md": "notion-md",
    "notion": "notion-md",
    "srt": "srt",
    "vtt": "vtt",
    "webvtt": "vtt",
    "html": "html",
    "logseq": "logseq",
    "anki": "anki",
    "tsv": "anki",
    "readwise-csv": "readwise-csv",
    "readwise": "readwise-csv",
    "readwise-api": "readwise-api",
    "tana": "tana",
    "tana-paste": "tana",
    "notion-api": "notion-api",
    "notion-rest": "notion-api",
}


def parse_export_formats(raw: str) -> List[str]:
    """Parse comma-separated `--export` / `--format` values into normalized format names."""
    if not raw or not raw.strip():
        return []
    out: List[str] = []
    for token in raw.split(","):
        key = token.strip().lower()
        if not key:
            continue
        if key == "all":
            for fmt in ALL_FILE_EXPORT_FORMATS:
                if fmt not in out:
                    out.append(fmt)
            continue
        if key in ("all-pkm", "everything"):
            for fmt in ALL_PKM_FILE_EXPORT_FORMATS:
                if fmt not in out:
                    out.append(fmt)
            continue
        if key not in _FORMAT_ALIASES:
            valid = ", ".join((*SUPPORTED_EXPORT_FORMATS, "all", "all-pkm"))
            raise ValueError(f"Unknown export format {token!r}. Valid options: {valid}")
        canonical = _FORMAT_ALIASES[key]
        if canonical not in out:
            out.append(canonical)
    return out


def _load_episode_data(episode_dir: Path) -> tuple[Dict[str, Any], Dict[str, Any], Optional[List[Dict[str, Any]]]]:
    meta_path = episode_dir / "metadata.json"
    notes_path = episode_dir / "notes.json"
    transcript_path = episode_dir / "transcript_raw.json"

    metadata: Dict[str, Any] = (
        json.loads(meta_path.read_text(encoding="utf-8"))
        if meta_path.exists()
        else {"episode_id": episode_dir.name}
    )
    if not isinstance(metadata, dict):
        raise ValueError("metadata.json root must be a JSON object.")

    fallback_transcript: Optional[List[Dict[str, Any]]] = None
    if transcript_path.exists():
        raw_t = json.loads(transcript_path.read_text(encoding="utf-8"))
        if isinstance(raw_t, list):
            fallback_transcript = raw_t
        elif isinstance(raw_t, dict):
            fallback_transcript = raw_t.get("turns") or raw_t.get("transcript") or raw_t.get("transcripts")

    if notes_path.exists():
        notes: Dict[str, Any] = json.loads(notes_path.read_text(encoding="utf-8"))
        if not isinstance(notes, dict):
            raise ValueError("notes.json root must be a JSON object.")
    elif fallback_transcript is not None:
        notes = {"episode_id": str(metadata.get("episode_id") or episode_dir.name), "turns": fallback_transcript}
    else:
        raise FileNotFoundError(
            f"Neither `notes.json` nor `transcript_raw.json` was found in {episode_dir}."
        )

    return metadata, notes, fallback_transcript


def export_episode_formats(
    episode_dir: Path | str,
    formats: Sequence[str],
    *,
    out_path: Optional[Path | str] = None,
    notion_token: Optional[str] = None,
    notion_database_id: Optional[str] = None,
    readwise_token: Optional[str] = None,
    obsidian_split_transcript: bool = False,
    obsidian_transcript_dir: str = "Transcripts",
) -> Dict[str, Any]:
    """Export an episode directory into one or more target formats."""
    from podcast_pipeline.exporters import (
        export_anki_tsv,
        export_clean_markdown,
        export_logseq,
        export_notion_rest_api,
        export_obsidian,
        export_readwise_api,
        export_readwise_csv,
        export_srt,
        export_standalone_html,
        export_tana,
        export_vtt,
    )
    from podcast_pipeline.render_notion_md import render_episode_files

    ep_dir = Path(episode_dir).expanduser().resolve()
    metadata, notes, fallback_transcript = _load_episode_data(ep_dir)

    single_custom_out = Path(out_path).expanduser().resolve() if (out_path and len(formats) == 1) else None
    out_root = Path(out_path).expanduser().resolve() if (out_path and len(formats) > 1) else ep_dir
    if len(formats) > 1:
        out_root.mkdir(parents=True, exist_ok=True)

    results: Dict[str, Any] = {}

    for fmt in formats:
        if fmt == "obsidian":
            dest = single_custom_out if single_custom_out else (out_root / "obsidian.md")
            export_obsidian(
                metadata,
                notes,
                out_path=dest,
                fallback_transcript=fallback_transcript,
                split_transcript=obsidian_split_transcript,
                transcript_subdir=obsidian_transcript_dir,
            )
            results["obsidian"] = str(dest)
            if obsidian_split_transcript:
                clean_sub = obsidian_transcript_dir.strip().strip("/\\") or "Transcripts"
                tr_file = dest.parent / clean_sub / f"{dest.stem}-transcript.md"
                if tr_file.exists():
                    results["obsidian_transcript"] = str(tr_file)
        elif fmt == "notion-md":
            notes_path = ep_dir / "notes.json"
            meta_path = ep_dir / "metadata.json"
            if notes_path.exists() and meta_path.exists():
                target_dir = single_custom_out.parent if (single_custom_out and single_custom_out.suffix) else (single_custom_out or out_root)
                payload = render_episode_files(
                    meta_path,
                    notes_path,
                    target_dir,
                    transcript_path=(ep_dir / "transcript_raw.json") if (ep_dir / "transcript_raw.json").exists() else None,
                )
                results["notion-md"] = payload["final_markdown_path"]
            else:
                from podcast_pipeline.exporters import export_notion_markdown

                dest = single_custom_out if single_custom_out else (out_root / "final_podwise.md")
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_text(
                    export_notion_markdown(metadata, notes, fallback_transcript=fallback_transcript),
                    encoding="utf-8",
                )
                results["notion-md"] = str(dest)
        elif fmt == "srt":
            dest = single_custom_out if single_custom_out else (out_root / "transcript.srt")
            dest.parent.mkdir(parents=True, exist_ok=True)
            content = export_srt(notes if notes.get("chapters") or notes.get("turns") else (fallback_transcript or []))
            dest.write_text(content, encoding="utf-8")
            results["srt"] = str(dest)
        elif fmt == "vtt":
            dest = single_custom_out if single_custom_out else (out_root / "transcript.vtt")
            dest.parent.mkdir(parents=True, exist_ok=True)
            content = export_vtt(notes if notes.get("chapters") or notes.get("turns") else (fallback_transcript or []))
            dest.write_text(content, encoding="utf-8")
            results["vtt"] = str(dest)
        elif fmt == "html":
            dest = single_custom_out if single_custom_out else (out_root / "reader.html")
            dest.parent.mkdir(parents=True, exist_ok=True)
            html_doc = export_standalone_html(metadata, notes, fallback_transcript=fallback_transcript)
            dest.write_text(html_doc, encoding="utf-8")
            results["html"] = str(dest)
        elif fmt == "markdown":
            dest = single_custom_out if single_custom_out else (out_root / "notes.md")
            export_clean_markdown(metadata, notes, out_path=dest, fallback_transcript=fallback_transcript)
            results["markdown"] = str(dest)
        elif fmt == "logseq":
            dest = single_custom_out if single_custom_out else (out_root / "logseq.md")
            export_logseq(metadata, notes, out_path=dest, fallback_transcript=fallback_transcript)
            results["logseq"] = str(dest)
        elif fmt == "anki":
            dest = single_custom_out if single_custom_out else (out_root / "anki_flashcards.tsv")
            export_anki_tsv(metadata, notes, out_path=dest, fallback_transcript=fallback_transcript)
            results["anki"] = str(dest)
        elif fmt == "readwise-csv":
            dest = single_custom_out if single_custom_out else (out_root / "readwise.csv")
            export_readwise_csv(metadata, notes, out_path=dest, fallback_transcript=fallback_transcript)
            results["readwise-csv"] = str(dest)
        elif fmt == "readwise-api":
            res = export_readwise_api(
                metadata,
                notes,
                token=readwise_token,
                fallback_transcript=fallback_transcript,
            )
            results["readwise-api"] = res
        elif fmt == "tana":
            dest = single_custom_out if single_custom_out else (out_root / "tana_paste.txt")
            export_tana(metadata, notes, out_path=dest, fallback_transcript=fallback_transcript)
            results["tana"] = str(dest)
        elif fmt == "notion-api":
            res = export_notion_rest_api(
                metadata,
                notes,
                token=notion_token,
                database_id=notion_database_id,
                fallback_transcript=fallback_transcript,
            )
            results["notion-api"] = res

    return results


# ---------------------------------------------------------------------------
# Subcommand handlers
# ---------------------------------------------------------------------------


def _cmd_ingest(args: argparse.Namespace) -> int:
    from podcast_pipeline.ingest import IngestionError, ingest_episode

    try:
        meta = ingest_episode(
            args.source,
            output_root=args.out_dir,
            skip_download=args.skip_download,
            dry_run=args.dry_run,
            episode_index=args.episode_index,
            guid=args.guid,
            title_match=args.title_match,
        )
    except IngestionError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if args.as_json:
        print(json.dumps(meta.to_dict(), ensure_ascii=False, indent=2))
    else:
        ep_dir = Path(args.out_dir) / meta.episode_id
        print(f"[ingest] [{meta.source_platform}] {meta.podcast.title} — {meta.episode.title}")
        print(f"  Episode ID : {meta.episode_id}")
        print(f"  Directory  : {ep_dir}")
        print(f"  Duration   : {meta.episode.duration_formatted} ({meta.episode.duration_seconds}s)")
    return 0


def _cmd_transcribe(args: argparse.Namespace) -> int:
    from podcast_pipeline.transcribe import run_transcription_pipeline

    payload = run_transcription_pipeline(
        args.episode_dir,
        output_dir=args.out_dir,
        asr_backend=args.asr_backend,
        asr_model=args.asr_model,
        diarization_backend=args.backend,
        num_speakers=args.num_speakers,
        language=args.language,
        batch_size=args.batch_size,
        max_chunk_duration=args.max_chunk_duration,
        force_diarize=args.force_diarize,
        prefer_rss_transcript=not getattr(args, "no_rss_transcript", False),
        verbose=True,
    )
    print(
        f"[transcribe] Completed {payload['turn_count']} turns "
        f"({payload['total_chars']} chars, backend={payload['models'].get('asr_backend', 'mlx')}, "
        f"RTF={payload['runtime_seconds']['rtf_total']:.3f})"
    )
    return 0


def _cmd_synthesize(args: argparse.Namespace) -> int:
    from podcast_pipeline.synthesize import SynthesisError, synthesize_episode

    force_bilingual: Optional[bool] = None
    if args.bilingual:
        force_bilingual = True
    elif args.single_lang:
        force_bilingual = False

    try:
        notes = synthesize_episode(
            args.episode_dir,
            llm=args.llm,
            force_bilingual=force_bilingual,
            target_lang=args.target_lang,
            max_transcript_chars=args.max_transcript_chars,
            out_path=args.out,
            verbose=True,
        )
    except SynthesisError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(
        f"[synthesize] Done | bilingual={notes['is_bilingual']} | "
        f"target_lang={notes.get('target_language')} | "
        f"takeaways={len(notes['takeaways'])} | qas={len(notes['qas'])} | "
        f"chapters={len(notes['chapters'])}"
    )
    return 0


def _cmd_export(args: argparse.Namespace) -> int:
    try:
        formats = parse_export_formats(args.format)
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2
    if not formats:
        print("ERROR: --format must specify at least one export target.", file=sys.stderr)
        return 2

    try:
        results = export_episode_formats(
            args.episode_dir,
            formats,
            out_path=args.out,
            notion_token=args.notion_token,
            notion_database_id=args.notion_database_id,
            readwise_token=args.readwise_token,
            obsidian_split_transcript=getattr(args, "obsidian_split_transcript", False),
            obsidian_transcript_dir=getattr(args, "obsidian_transcript_dir", "Transcripts"),
        )
    except (FileNotFoundError, ValueError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(json.dumps({"status": "ok", "exports": results}, ensure_ascii=False, indent=2))
    return 0


def _cmd_run(args: argparse.Namespace) -> int:
    from podcast_pipeline.ingest import IngestionError, ingest_episode
    from podcast_pipeline.synthesize import SynthesisError, synthesize_episode
    from podcast_pipeline.transcribe import run_transcription_pipeline

    try:
        export_formats = parse_export_formats(args.export) if args.export else []
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    # Stage 1: Ingest
    print(f"[1/4] Ingesting: {args.source}")
    try:
        meta = ingest_episode(
            args.source,
            output_root=args.out_dir,
            skip_download=args.skip_download,
        )
    except IngestionError as exc:
        print(f"ERROR (ingest): {exc}", file=sys.stderr)
        return 1

    ep_dir = Path(args.out_dir).expanduser().resolve() / meta.episode_id
    print(f"      -> {ep_dir} ({meta.episode.title})")

    # Stage 2: Transcribe
    print(f"[2/4] Transcribing locally (asr_backend={args.asr_backend}, diarization={args.backend})...")
    run_transcription_pipeline(
        ep_dir,
        asr_backend=args.asr_backend,
        diarization_backend=args.backend,
        num_speakers=args.num_speakers,
        language=args.language,
        prefer_rss_transcript=not getattr(args, "no_rss_transcript", False),
        verbose=True,
    )

    # Stage 3: Synthesize
    skip_synth = args.no_synthesize or (args.llm or "").strip().lower() == "none"
    if not skip_synth:
        print(f"[3/4] Synthesizing Podwise notes (llm={args.llm})...")
        force_bi: Optional[bool] = True if args.bilingual else (False if args.single_lang else None)
        try:
            synthesize_episode(
                ep_dir,
                llm=args.llm,
                force_bilingual=force_bi,
                target_lang=args.target_lang,
                verbose=True,
            )
        except SynthesisError as exc:
            print(f"ERROR (synthesize): {exc}", file=sys.stderr)
            return 1
    else:
        print("[3/4] Skipping LLM synthesis (--no-synthesize / --llm none).")

    # Stage 4: Export
    if export_formats:
        print(f"[4/4] Exporting formats: {', '.join(export_formats)}")
        try:
            results = export_episode_formats(
                ep_dir,
                export_formats,
                obsidian_split_transcript=getattr(args, "obsidian_split_transcript", False),
                obsidian_transcript_dir=getattr(args, "obsidian_transcript_dir", "Transcripts"),
            )
        except (FileNotFoundError, ValueError, RuntimeError) as exc:
            print(f"ERROR (export): {exc}", file=sys.stderr)
            return 1
        print(json.dumps({"status": "ok", "episode_dir": str(ep_dir), "exports": results}, ensure_ascii=False, indent=2))
    else:
        print(f"[4/4] Done! Episode artifacts saved in {ep_dir}")
    return 0


def _resolve_feeds_file(episodes_dir: str, feeds_file: Optional[str]) -> Path:
    if feeds_file:
        return Path(feeds_file)
    return Path(episodes_dir) / "feeds.json"


def _cmd_feed_add(args: argparse.Namespace) -> int:
    from podcast_pipeline.feeds import FeedError, add_feed

    feeds_path = _resolve_feeds_file(args.episodes_dir, args.feeds_file)
    try:
        entry = add_feed(args.url, feeds_file=feeds_path, title=args.title)
    except FeedError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    print(json.dumps({"status": "ok", "feed": entry}, ensure_ascii=False, indent=2))
    return 0


def _cmd_feed_import(args: argparse.Namespace) -> int:
    from podcast_pipeline.feeds import FeedError, import_opml

    feeds_path = _resolve_feeds_file(args.episodes_dir, args.feeds_file)
    try:
        result = import_opml(args.opml_file, feeds_file=feeds_path)
    except FeedError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    print(json.dumps({"status": "ok", **result}, ensure_ascii=False, indent=2))
    return 0


def _cmd_feed_list(args: argparse.Namespace) -> int:
    from podcast_pipeline.feeds import list_feeds

    feeds_path = _resolve_feeds_file(args.episodes_dir, args.feeds_file)
    feeds = list_feeds(feeds_file=feeds_path)
    if args.as_json:
        print(json.dumps({"feeds": feeds}, ensure_ascii=False, indent=2))
        return 0
    if not feeds:
        print(f"No subscribed feeds in {feeds_path}. Add one with `podlocal feed add <rss_url>`.")
        return 0
    for f in feeds:
        print(f"- [{f['id']}] {f.get('title') or '(untitled)'} — {f['url']}")
    return 0


def _cmd_feed_remove(args: argparse.Namespace) -> int:
    from podcast_pipeline.feeds import remove_feed

    feeds_path = _resolve_feeds_file(args.episodes_dir, args.feeds_file)
    removed = remove_feed(args.feed_id, feeds_file=feeds_path)
    if not removed:
        print(f"ERROR: Feed {args.feed_id!r} not found in {feeds_path}.", file=sys.stderr)
        return 1
    print(json.dumps({"status": "ok", "removed": args.feed_id}, ensure_ascii=False))
    return 0


def _cmd_watch(args: argparse.Namespace) -> int:
    from podcast_pipeline.feeds import watch_feeds

    try:
        formats = parse_export_formats(args.export) if args.export else []
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    feeds_path = _resolve_feeds_file(args.episodes_dir, args.feeds_file)
    summary = watch_feeds(
        episodes_dir=args.episodes_dir,
        feeds_file=feeds_path,
        once=args.once,
        interval=args.interval,
        limit_per_feed=args.limit,
        llm=args.llm,
        target_lang=args.target_lang,
        export_formats=formats,
        backend=args.backend,
        asr_backend=args.asr_backend,
        verbose=True,
    )
    print(json.dumps({"status": "ok", **summary}, ensure_ascii=False, indent=2))
    return 0


def _cmd_ask(args: argparse.Namespace) -> int:
    from podcast_pipeline.synthesize import ask_episode, ask_library

    question = str(args.question or "").strip()
    if not question:
        print("ERROR: Question must be non-empty.", file=sys.stderr)
        return 1

    if args.episode:
        cand = Path(args.episode).expanduser()
        if not cand.is_dir():
            cand = Path(args.episodes_dir).expanduser().resolve() / args.episode
        if not cand.is_dir():
            print(f"ERROR: Episode directory not found: {args.episode}", file=sys.stderr)
            return 1
        metadata, notes, fallback_transcript = _load_episode_data(cand.resolve())
        result = ask_episode(
            metadata,
            notes,
            question,
            llm=args.llm,
            top_k=args.top_k,
            fallback_transcript=fallback_transcript,
        )
        result["scope"] = "episode"
        result["episode_id"] = str(metadata.get("episode_id") or cand.name)
    else:
        root = Path(args.episodes_dir).expanduser().resolve()
        loaded: List[Dict[str, Any]] = []
        if root.is_dir():
            for child in sorted(root.iterdir()):
                if not child.is_dir():
                    continue
                if not ((child / "notes.json").is_file() or (child / "transcript_raw.json").is_file()):
                    continue
                try:
                    meta, notes, fallback_t = _load_episode_data(child)
                    loaded.append(
                        {
                            "episode_id": str(meta.get("episode_id") or child.name),
                            "metadata": meta,
                            "notes": notes,
                            "fallback_transcript": fallback_t,
                        }
                    )
                except Exception:
                    continue
        if not loaded and args.demo:
            from podcast_pipeline.web.demo_data import get_demo_episodes

            for ep_id, (meta, notes) in get_demo_episodes().items():
                loaded.append(
                    {
                        "episode_id": ep_id,
                        "metadata": meta,
                        "notes": notes,
                    }
                )
        result = ask_library(
            loaded,
            question,
            llm=args.llm,
            top_k=args.top_k,
        )

    if args.as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(result.get("answer", ""))
        citations = result.get("citations") or []
        if citations:
            print("\nCitations:")
            for c in citations:
                ep_prefix = f"{c['episode_title']} · " if c.get("episode_title") else ""
                print(f"  - [{ep_prefix}{c.get('time', '00:00:00')}] {c.get('speaker', 'Speaker')}: {c.get('snippet', '')}")
    return 0


def _cmd_search(args: argparse.Namespace) -> int:
    from podcast_pipeline.feeds import FeedError, preview_feed_episodes, search_podcasts

    try:
        if args.episodes:
            preview = preview_feed_episodes(args.episodes, limit=args.limit)
            if args.as_json:
                print(json.dumps(preview, ensure_ascii=False, indent=2))
                return 0
            print(f"{preview['title']} ({preview['feed_url']})")
            for ep in preview["episodes"]:
                dur = f" [{ep['duration']}]" if ep.get("duration") else ""
                pub = f" ({ep['published'][:16]})" if ep.get("published") else ""
                print(f"  {ep['episode_index'] + 1:>2}. {ep['title']}{dur}{pub}")
                if ep.get("audio_url"):
                    print(f"      audio: {ep['audio_url']}")
            return 0

        if not args.query:
            print("ERROR: Provide a podcast search query or --episodes <feed_url>.", file=sys.stderr)
            return 2

        results = search_podcasts(args.query, country=args.country, limit=args.limit)
    except FeedError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if args.as_json:
        print(json.dumps({"query": args.query, "country": args.country, "results": results}, ensure_ascii=False, indent=2))
        return 0
    if not results:
        print(f"No podcasts found for {args.query!r}.")
        return 0
    for idx, show in enumerate(results, start=1):
        genres = ", ".join(show.get("genres") or [])
        genre_str = f" [{genres}]" if genres else ""
        print(f"{idx:>2}. {show['title']} — {show['author']} ({show['track_count']} eps){genre_str}")
        print(f"    RSS: {show['feed_url']}")
    return 0


def _cmd_ui(args: argparse.Namespace) -> int:
    try:
        from podcast_pipeline.web.server import serve
    except ImportError as exc:
        print(f"ERROR: Local Web UI module is unavailable: {exc}", file=sys.stderr)
        return 1

    kwargs: Dict[str, Any] = {
        "episodes_dir": Path(args.episodes_dir),
        "host": args.host,
        "port": args.port,
        "demo": args.demo,
        "open_browser": not args.no_open,
    }
    if getattr(args, "api_token", None):
        kwargs["api_token"] = args.api_token
    serve(**kwargs)
    return 0


def _cmd_mcp(args: argparse.Namespace) -> int:
    from podcast_pipeline.mcp_server import serve_stdio

    return serve_stdio(episodes_dir=Path(args.episodes_dir))


def collect_doctor_report(episodes_dir: Path | str = DEFAULT_EPISODES_DIR) -> Dict[str, Any]:
    """Run a fast, zero-network local environment and library path diagnostic."""
    import importlib.util
    import platform
    import shutil

    from podcast_pipeline.config_store import resolve_saved_llm_config

    ep_root = Path(episodes_dir).expanduser().resolve()
    exists = ep_root.is_dir()
    points_to_single = exists and ((ep_root / "notes.json").is_file() or (ep_root / "transcript_raw.json").is_file())
    readable_count = 0
    skipped_unreadable = 0
    if exists:
        for child in sorted(ep_root.iterdir()):
            if not child.is_dir():
                continue
            if not ((child / "notes.json").is_file() or (child / "transcript_raw.json").is_file()):
                continue
            try:
                _load_episode_data(child)
                readable_count += 1
            except Exception:
                skipped_unreadable += 1

    hint: Optional[str] = None
    if not exists:
        hint = "Episodes directory does not exist yet; check --episodes-dir or run `podlocal run` first."
    elif points_to_single and readable_count == 0:
        hint = "--episodes-dir points to a single episode folder; pass its parent library directory instead."
    elif readable_count == 0 and skipped_unreadable > 0:
        hint = "Direct child folders exist but failed to load during scan."

    saved_llm = resolve_saved_llm_config()
    return {
        "version": __version__,
        "python": platform.python_version(),
        "platform": platform.system(),
        "machine": platform.machine(),
        "audio_tools": {
            "afconvert": bool(Path("/usr/bin/afconvert").is_file() or shutil.which("afconvert")),
            "ffmpeg": bool(shutil.which("ffmpeg")),
        },
        "asr_packages": {
            "mlx_audio": importlib.util.find_spec("mlx_audio") is not None,
            "senko": importlib.util.find_spec("senko") is not None,
            "faster_whisper": importlib.util.find_spec("faster_whisper") is not None,
        },
        "episodes_library": {
            "episodes_dir": str(ep_root),
            "exists": exists,
            "points_to_single_episode": points_to_single,
            "readable_episodes_count": readable_count,
            "skipped_unreadable_count": skipped_unreadable,
            "hint": hint,
        },
        "saved_llm_config": {
            "configured": saved_llm is not None,
            "provider": saved_llm.get("provider") if saved_llm else None,
            "model": saved_llm.get("model") if saved_llm else None,
        },
        "sync_env_configured": {
            "notion_token_set": bool(os.environ.get("NOTION_TOKEN", "").strip()),
            "notion_database_id_set": bool(os.environ.get("NOTION_DATABASE_ID", "").strip()),
            "readwise_token_set": bool(os.environ.get("READWISE_TOKEN", "").strip()),
            "podlocal_api_token_set": bool(os.environ.get("PODLOCAL_API_TOKEN", "").strip()),
        },
    }


def _cmd_doctor(args: argparse.Namespace) -> int:
    report = collect_doctor_report(args.episodes_dir)
    if args.as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
        return 0
    lib = report["episodes_library"]
    asr = report["asr_packages"]
    aud = report["audio_tools"]
    llm = report["saved_llm_config"]
    print(f"PodLocal {report['version']} (Python {report['python']} on {report['platform']} {report['machine']})")
    print(f"  Audio tools : afconvert={'yes' if aud['afconvert'] else 'no'}, ffmpeg={'yes' if aud['ffmpeg'] else 'no'}")
    print(
        f"  Local ASR   : mlx_audio={'yes' if asr['mlx_audio'] else 'no'}, "
        f"senko={'yes' if asr['senko'] else 'no'}, faster_whisper={'yes' if asr['faster_whisper'] else 'no'}"
    )
    print(
        f"  Library     : exists={'yes' if lib['exists'] else 'no'}, "
        f"readable_episodes={lib['readable_episodes_count']}, skipped_unreadable={lib['skipped_unreadable_count']}"
    )
    if lib.get("hint"):
        print(f"  Library hint: {lib['hint']}")
    if llm["configured"]:
        print(f"  Saved LLM   : {llm['provider']} ({llm['model']})")
    else:
        print("  Saved LLM   : none saved (will probe local Ollama or environment variables on --llm auto)")
    return 0


# ---------------------------------------------------------------------------
# Parser builder & entrypoint
# ---------------------------------------------------------------------------


def build_parser() -> argparse.ArgumentParser:
    """Build the unified `podlocal` / `podcast-notes` argument parser."""
    parser = argparse.ArgumentParser(
        prog="podlocal",
        description=(
            "PodLocal — Open-Source Local Podwise on Apple Silicon: "
            "ingest, diarize, transcribe, synthesize, export, and browse podcasts locally."
        ),
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")

    sub = parser.add_subparsers(dest="command", required=True)

    # run
    p_run = sub.add_parser(
        "run",
        help="Run the full end-to-end pipeline (ingest -> transcribe -> synthesize -> export).",
    )
    p_run.add_argument("source", help="Podcast URL (Xiaoyuzhou, Apple, Spotify, YouTube, RSS) or local audio path.")
    p_run.add_argument(
        "--llm",
        default="auto",
        help="LLM provider for synthesis: auto | none | ollama:<model> | gemini:<model> | groq:<model> | deepseek:<model> | openrouter:<model> | siliconflow:<model> | openai:<model> | xai:<model> | mistral:<model> (default: auto).",
    )
    p_run.add_argument(
        "--export",
        default="obsidian,notion-md,srt,html",
        help="Comma-separated export formats: obsidian,notion-md,srt,vtt,html,markdown,logseq,anki,readwise-csv,readwise-api,tana,notion-api,all,all-pkm.",
    )
    p_run.add_argument("--out-dir", default=DEFAULT_EPISODES_DIR, help="Root directory for episode folders (default: episodes).")
    p_run.add_argument("--asr-backend", choices=["auto", "mlx", "faster-whisper", "cloud"], default="auto", help="ASR backend: auto (MLX -> faster-whisper -> cloud key), mlx, faster-whisper, or cloud.")
    p_run.add_argument("--no-rss-transcript", action="store_true", help="Ignore official RSS <podcast:transcript> and run audio ASR.")
    p_run.add_argument("--backend", choices=["senko", "sortformer", "sherpa-onnx", "auto"], default="senko", help="Diarization backend: senko (CoreML), sortformer (MLX), sherpa-onnx (Linux/Windows/Docker), or auto (default: senko).")
    p_run.add_argument("--language", default=None, help="Optional ASR language hint (e.g. Chinese, English).")
    p_run.add_argument("--num-speakers", type=int, default=None, help="Optional expected speaker count.")
    p_run.add_argument("--skip-download", action="store_true", help="Do not re-download audio if already present.")
    p_run.add_argument("--no-synthesize", action="store_true", help="Stop after transcription (skip Stage-3 LLM synthesis).")
    bi_grp_run = p_run.add_mutually_exclusive_group()
    bi_grp_run.add_argument("--bilingual", action="store_true", help="Force bilingual notes output.")
    bi_grp_run.add_argument("--single-lang", action="store_true", help="Force single-language notes output.")
    p_run.add_argument(
        "--target-lang",
        choices=list(SUPPORTED_TARGET_LANG_CHOICES),
        default=None,
        help="Target bilingual translation language: none | zh | en | ja | ko | es | fr | de | pt.",
    )
    p_run.add_argument(
        "--obsidian-split-transcript",
        action="store_true",
        help="Write the full Obsidian transcript into a separate Transcripts/ companion note linked via [[wiki-link]].",
    )
    p_run.add_argument(
        "--obsidian-transcript-dir",
        default="Transcripts",
        help="Subfolder name for split Obsidian transcripts (default: Transcripts).",
    )
    p_run.set_defaults(func=_cmd_run)

    # ingest
    p_ing = sub.add_parser("ingest", help="Stage 1: Fetch metadata, shownotes, and audio from URL or local file.")
    p_ing.add_argument("source", help="Episode URL, share text, RSS feed URL, or local audio file.")
    p_ing.add_argument("--out-dir", default=DEFAULT_EPISODES_DIR, help="Root directory for episode folders (default: episodes).")
    p_ing.add_argument("--skip-download", action="store_true", help="Fetch metadata/shownotes only without downloading audio.")
    p_ing.add_argument("--dry-run", action="store_true", help="Parse metadata without writing files.")
    p_ing.add_argument("--episode-index", type=int, default=0, help="RSS item index (default: 0).")
    p_ing.add_argument("--guid", default=None, help="Match specific RSS episode GUID.")
    p_ing.add_argument("--title-match", default=None, help="Match RSS episode by title substring.")
    p_ing.add_argument("--json", action="store_true", dest="as_json", help="Print EpisodeMetadata as JSON.")
    p_ing.set_defaults(func=_cmd_ingest)

    # transcribe
    p_tr = sub.add_parser("transcribe", help="Stage 2: Local speaker diarization + ASR transcription (MLX or faster-whisper).")
    p_tr.add_argument("episode_dir", help="Path to episode directory or audio file.")
    p_tr.add_argument("--asr-backend", choices=["auto", "mlx", "faster-whisper", "cloud"], default="auto", help="ASR backend: auto, mlx, faster-whisper, or cloud (default: auto).")
    p_tr.add_argument("--no-rss-transcript", action="store_true", help="Ignore official RSS <podcast:transcript> and force audio ASR.")
    p_tr.add_argument("--backend", choices=["senko", "sortformer", "sherpa-onnx", "auto"], default="senko", help="Diarization backend: senko (CoreML), sortformer (MLX), sherpa-onnx (Linux/Windows/Docker), or auto (default: senko).")
    p_tr.add_argument("--asr-model", default="mlx-community/Qwen3-ASR-1.7B-8bit", help="MLX Qwen3-ASR model ID.")
    p_tr.add_argument("--num-speakers", type=int, default=None, help="Optional expected speaker count.")
    p_tr.add_argument("--language", default=None, help="Optional ASR language hint.")
    p_tr.add_argument("--batch-size", type=int, default=8, help="ASR batch size (default: 8).")
    p_tr.add_argument("--max-chunk-duration", type=float, default=28.0, help="Max speech slice duration in seconds.")
    p_tr.add_argument("--force-diarize", action="store_true", help="Re-run diarization even if diarization.json exists.")
    p_tr.add_argument("--out-dir", default=None, help="Optional output directory override.")
    p_tr.set_defaults(func=_cmd_transcribe)

    # synthesize
    p_syn = sub.add_parser("synthesize", help="Stage 3: Standalone LLM synthesis & multi-language bilingual translation.")
    p_syn.add_argument("episode_dir", help="Episode directory containing transcript_raw.json.")
    p_syn.add_argument(
        "--llm",
        default="auto",
        help="LLM specifier: auto | ollama:<model> | gemini:<model> | groq:<model> | deepseek:<model> | openrouter:<model> | siliconflow:<model> | openai:<model> | xai:<model> | mistral:<model> (default: auto).",
    )
    bi_grp = p_syn.add_mutually_exclusive_group()
    bi_grp.add_argument("--bilingual", action="store_true", help="Force bilingual output.")
    bi_grp.add_argument("--single-lang", action="store_true", help="Force single-language output.")
    p_syn.add_argument(
        "--target-lang",
        choices=list(SUPPORTED_TARGET_LANG_CHOICES),
        default=None,
        help="Target bilingual translation language: none | zh | en | ja | ko | es | fr | de | pt.",
    )
    p_syn.add_argument("--max-transcript-chars", type=int, default=48_000, help="Context threshold before chunking turns.")
    p_syn.add_argument("--out", default=None, help="Optional output path for notes.json.")
    p_syn.set_defaults(func=_cmd_synthesize)

    # export
    p_exp = sub.add_parser(
        "export",
        help="Stage 4: Export episode notes/transcript to Obsidian, Notion, Logseq, Anki, Readwise, Tana, Markdown, SRT, VTT, or HTML.",
    )
    p_exp.add_argument("episode_dir", help="Episode directory containing notes.json (or transcript_raw.json).")
    p_exp.add_argument(
        "--format",
        required=True,
        help="Export format(s): obsidian | notion-md | srt | vtt | html | markdown | logseq | anki | readwise-csv | readwise-api | tana | notion-api | all | all-pkm.",
    )
    p_exp.add_argument("--out", default=None, help="Optional output file path (single format) or directory (multiple formats).")
    p_exp.add_argument("--notion-token", default=None, help="Optional Notion integration token (defaults to NOTION_TOKEN env var).")
    p_exp.add_argument("--notion-database-id", default=None, help="Optional Notion database ID (defaults to NOTION_DATABASE_ID env var).")
    p_exp.add_argument("--readwise-token", default=None, help="Optional Readwise access token (defaults to READWISE_TOKEN env var).")
    p_exp.add_argument(
        "--obsidian-split-transcript",
        action="store_true",
        help="Write the full Obsidian transcript into a separate Transcripts/ companion note linked via [[wiki-link]].",
    )
    p_exp.add_argument(
        "--obsidian-transcript-dir",
        default="Transcripts",
        help="Subfolder name for split Obsidian transcripts (default: Transcripts).",
    )
    p_exp.set_defaults(func=_cmd_export)

    # feed
    p_feed = sub.add_parser("feed", help="Manage subscribed RSS podcast feeds and OPML imports.")
    feed_sub = p_feed.add_subparsers(dest="feed_command", required=True)

    p_fa = feed_sub.add_parser("add", help="Subscribe to an RSS/Atom podcast feed URL.")
    p_fa.add_argument("url", help="RSS or Atom podcast feed URL.")
    p_fa.add_argument("--title", default=None, help="Optional display title override.")
    p_fa.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes directory (default: episodes).")
    p_fa.add_argument("--feeds-file", default=None, help="Optional path to feeds.json.")
    p_fa.set_defaults(func=_cmd_feed_add)

    p_fi = feed_sub.add_parser("import", help="Import podcast subscriptions from an OPML file.")
    p_fi.add_argument("opml_file", help="Path to .opml subscription export file.")
    p_fi.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes directory (default: episodes).")
    p_fi.add_argument("--feeds-file", default=None, help="Optional path to feeds.json.")
    p_fi.set_defaults(func=_cmd_feed_import)

    p_fl = feed_sub.add_parser("list", help="List subscribed podcast feeds.")
    p_fl.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes directory (default: episodes).")
    p_fl.add_argument("--feeds-file", default=None, help="Optional path to feeds.json.")
    p_fl.add_argument("--json", action="store_true", dest="as_json", help="Print feeds list as JSON.")
    p_fl.set_defaults(func=_cmd_feed_list)

    p_fr = feed_sub.add_parser("remove", help="Remove a subscribed podcast feed by ID or URL.")
    p_fr.add_argument("feed_id", help="Feed ID (from `podlocal feed list`) or exact URL.")
    p_fr.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes directory (default: episodes).")
    p_fr.add_argument("--feeds-file", default=None, help="Optional path to feeds.json.")
    p_fr.set_defaults(func=_cmd_feed_remove)

    # watch
    p_watch = sub.add_parser("watch", help="Check subscribed RSS feeds and auto-process new episodes.")
    p_watch.add_argument("--once", action="store_true", help="Run a single check cycle and exit (cron-friendly).")
    p_watch.add_argument("--interval", type=int, default=3600, help="Polling interval in seconds when daemonized (default: 3600).")
    p_watch.add_argument("--limit", type=int, default=1, help="Max new episodes to pull per feed per check (default: 1).")
    p_watch.add_argument("--llm", default="auto", help="LLM provider for synthesis (default: auto, or none).")
    p_watch.add_argument(
        "--target-lang",
        choices=list(SUPPORTED_TARGET_LANG_CHOICES),
        default=None,
        help="Target bilingual translation language: none | zh | en | ja | ko | es | fr | de | pt.",
    )
    p_watch.add_argument("--export", default="obsidian,srt,html", help="Comma-separated export formats (default: obsidian,srt,html).")
    p_watch.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes directory (default: episodes).")
    p_watch.add_argument("--feeds-file", default=None, help="Optional path to feeds.json.")
    p_watch.add_argument("--asr-backend", choices=["auto", "mlx", "faster-whisper", "cloud"], default="auto", help="ASR backend (default: auto).")
    p_watch.add_argument("--backend", choices=["senko", "sortformer", "sherpa-onnx", "auto"], default="senko", help="Diarization backend: senko (CoreML), sortformer (MLX), sherpa-onnx (Linux/Windows/Docker), or auto (default: senko).")
    p_watch.set_defaults(func=_cmd_watch)

    # ask
    p_ask = sub.add_parser(
        "ask",
        help="Ask a grounded question across your entire podcast library (or a single episode).",
    )
    p_ask.add_argument("question", help="Question in English or Chinese.")
    p_ask.add_argument("--episode", default=None, help="Optional single episode ID or directory path (default: search all episodes).")
    p_ask.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes library directory (default: episodes).")
    p_ask.add_argument("--llm", default="auto", help="LLM provider: auto | none | ollama:<model> | gemini:<model> | groq:<model> | deepseek:<model> | openai:<model> (default: auto).")
    p_ask.add_argument("--top-k", type=int, default=6, help="Max retrieved context passages (default: 6).")
    p_ask.add_argument("--demo", action="store_true", help="Fall back to built-in demo episodes when episodes-dir is empty.")
    p_ask.add_argument("--json", action="store_true", dest="as_json", help="Print structured JSON with answer and citations.")
    p_ask.set_defaults(func=_cmd_ask)

    # search
    p_search = sub.add_parser(
        "search",
        help="Search global podcasts via Apple Podcasts directory or preview episodes from an RSS feed.",
    )
    p_search.add_argument("query", nargs="?", default="", help="Podcast name, host, or topic to search.")
    p_search.add_argument("--country", default="us", help="2-letter storefront country code (default: us; e.g. cn, jp, kr, gb).")
    p_search.add_argument("--limit", type=int, default=12, help="Max results or episodes to return (default: 12).")
    p_search.add_argument("--episodes", default=None, help="Preview recent episodes from a specific RSS feed URL.")
    p_search.add_argument("--json", action="store_true", dest="as_json", help="Print results as JSON.")
    p_search.set_defaults(func=_cmd_search)

    # ui
    p_ui = sub.add_parser("ui", help="Launch the local PodLocal Interactive Web Reader.")
    p_ui.add_argument("--host", default="127.0.0.1", help="Bind host (default: 127.0.0.1).")
    p_ui.add_argument("--port", type=int, default=8765, help="Bind port (default: 8765).")
    p_ui.add_argument("--episodes-dir", default=DEFAULT_EPISODES_DIR, help="Episodes library directory (default: episodes).")
    p_ui.add_argument("--demo", action="store_true", help="Include built-in bilingual demo episode & synthesized audio.")
    p_ui.add_argument("--no-open", action="store_true", help="Do not automatically open the default web browser.")
    p_ui.add_argument(
        "--api-token",
        default=None,
        help="Optional Bearer token protecting Web UI & /api/* (defaults to $PODLOCAL_API_TOKEN if set).",
    )
    p_ui.set_defaults(func=_cmd_ui)

    # mcp
    p_mcp = sub.add_parser(
        "mcp",
        help="Start the PodLocal Model Context Protocol (MCP) STDIO server for Cursor, Windsurf, Raycast, Codex, and MCP clients.",
    )
    p_mcp.add_argument(
        "--episodes-dir",
        default=os.environ.get("PODLOCAL_EPISODES_DIR", DEFAULT_EPISODES_DIR),
        help="Episodes library directory (default: $PODLOCAL_EPISODES_DIR or episodes).",
    )
    p_mcp.set_defaults(func=_cmd_mcp)

    # doctor
    p_doc = sub.add_parser(
        "doctor",
        help="Run a fast, zero-network local check of audio tools, ASR packages, and --episodes-dir.",
    )
    p_doc.add_argument(
        "--episodes-dir",
        default=os.environ.get("PODLOCAL_EPISODES_DIR", DEFAULT_EPISODES_DIR),
        help="Episodes library directory to inspect (default: $PODLOCAL_EPISODES_DIR or episodes).",
    )
    p_doc.add_argument("--json", action="store_true", dest="as_json", help="Print diagnostic report as JSON.")
    p_doc.set_defaults(func=_cmd_doctor)

    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
