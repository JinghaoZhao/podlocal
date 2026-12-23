"""Model Context Protocol (MCP) STDIO server for PodLocal.

Exposes PodLocal's local-first podcast discovery, speaker-diarized transcription,
structured bilingual notes, timestamp-cited library Q&A, and 11 PKM exporters
over JSON-RPC 2.0 STDIO for Cursor, Windsurf, Raycast, Cline, Zed, Codex,
OpenClaw, and Google Antigravity.

Usage:
    podlocal mcp --episodes-dir ./episodes
    podlocal-mcp --episodes-dir ./episodes
    python -m podcast_pipeline.mcp_server --episodes-dir ./episodes
"""

from __future__ import annotations

import argparse
import contextlib
import io
import json
import os
import sys
from pathlib import Path
from typing import Any, BinaryIO, Dict, List, Optional, Sequence

from podcast_pipeline.cli import __version__

SUPPORTED_PROTOCOL_VERSIONS = (
    "2025-03-26",
    "2024-11-05",
)
DEFAULT_PROTOCOL_VERSION = "2024-11-05"


def _resolve_episode_dir(episodes_dir: Path, episode_id: str) -> Path:
    """Resolve an episode directory safely without allowing path traversal outside episodes_dir unless it is an explicit existing directory."""
    raw = str(episode_id or "").strip()
    if not raw:
        raise ValueError("episode_id is required.")
    root = episodes_dir.expanduser().resolve()
    candidate = (root / raw).resolve()
    if candidate.is_dir() and (candidate == root or root in candidate.parents):
        return candidate
    direct = Path(raw).expanduser().resolve()
    if direct.is_dir() and ((direct / "notes.json").is_file() or (direct / "transcript_raw.json").is_file()):
        return direct
    raise FileNotFoundError(f"Episode not found: {raw} (searched under {root})")


def get_mcp_tools() -> List[Dict[str, Any]]:
    """Return MCP tool definitions with strict JSON Schemas and MCP safety annotations."""
    return [
        {
            "name": "search_podcasts",
            "description": (
                "Search global podcasts via the Apple Podcasts directory by keyword, "
                "or preview recent episodes (with audio URLs and durations) from an RSS feed URL."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": {
                        "type": "string",
                        "description": "Podcast show name, host, or topic to search (omit if feed_url is provided).",
                    },
                    "feed_url": {
                        "type": "string",
                        "description": "Optional RSS feed URL to preview recent episodes from.",
                    },
                    "country": {
                        "type": "string",
                        "description": "2-letter Apple Podcasts storefront country code (default: 'us'; e.g. 'cn', 'jp', 'kr', 'gb').",
                        "default": "us",
                    },
                    "limit": {
                        "type": "integer",
                        "description": "Maximum shows or episodes to return (1-25, default: 10).",
                        "default": 10,
                        "minimum": 1,
                        "maximum": 25,
                    },
                },
                "additionalProperties": False,
            },
            "annotations": {
                "title": "Search Podcasts & Preview Feeds",
                "readOnlyHint": True,
                "destructiveHint": False,
                "idempotentHint": True,
                "openWorldHint": True,
            },
        },
        {
            "name": "list_episodes",
            "description": (
                "List locally transcribed and synthesized podcast episodes in the PodLocal library "
                "(scanning direct child folders up to `limit`), returning episode IDs, titles, podcast names, "
                "durations, summary previews, and read-only path diagnostics (`episodes_dir_exists`, "
                "`points_to_single_episode`, `skipped_unreadable_count`, `using_demo_fallback`)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "limit": {
                        "type": "integer",
                        "description": "Maximum number of episodes to return (default: 25).",
                        "default": 25,
                        "minimum": 1,
                        "maximum": 200,
                    },
                    "include_demo": {
                        "type": "boolean",
                        "description": "Include built-in bilingual demo episode if the local library is empty (default: false).",
                        "default": False,
                    },
                },
                "additionalProperties": False,
            },
            "annotations": {
                "title": "List Local Podcast Episodes",
                "readOnlyHint": True,
                "destructiveHint": False,
                "idempotentHint": True,
                "openWorldHint": False,
            },
        },
        {
            "name": "get_episode_notes",
            "description": (
                "Read structured Podwise-style notes for a local podcast episode: summary, key takeaways, "
                "Q&A, glossary keywords, 2-level mindmap, highlights, chapters, and optional speaker-labeled transcript turns."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "episode_id": {
                        "type": "string",
                        "description": "Episode ID (directory name under episodes_dir) or path to an episode folder.",
                    },
                    "include_transcript": {
                        "type": "boolean",
                        "description": "Include speaker-diarized transcript turns in the response (default: false to keep context compact).",
                        "default": False,
                    },
                    "max_turns": {
                        "type": "integer",
                        "description": "Maximum transcript turns to include when include_transcript is true (default: 80).",
                        "default": 80,
                        "minimum": 1,
                        "maximum": 1000,
                    },
                },
                "required": ["episode_id"],
                "additionalProperties": False,
            },
            "annotations": {
                "title": "Get Structured Episode Notes",
                "readOnlyHint": True,
                "destructiveHint": False,
                "idempotentHint": True,
                "openWorldHint": False,
            },
        },
        {
            "name": "ask_podcast_library",
            "description": (
                "Ask a grounded question across your entire transcribed podcast library (or a single episode). "
                "Uses local BM25 passage retrieval (plus optional configured LLM) and returns answers with [HH:MM:SS] timestamp citations."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "question": {
                        "type": "string",
                        "description": "Natural-language question to ask across your podcast transcripts and notes.",
                    },
                    "episode_id": {
                        "type": "string",
                        "description": "Optional single episode ID to restrict search to one episode.",
                    },
                    "llm": {
                        "type": "string",
                        "description": "LLM specifier: 'none' (100% offline BM25 citations), 'auto', 'ollama:<model>', 'gemini:<model>', etc. (default: 'auto').",
                        "default": "auto",
                    },
                    "top_k": {
                        "type": "integer",
                        "description": "Number of top cited passages to retrieve (default: 6).",
                        "default": 6,
                        "minimum": 1,
                        "maximum": 20,
                    },
                },
                "required": ["question"],
                "additionalProperties": False,
            },
            "annotations": {
                "title": "Ask Podcast Library (Cited Q&A)",
                "readOnlyHint": True,
                "destructiveHint": False,
                "idempotentHint": True,
                "openWorldHint": False,
            },
        },
        {
            "name": "transcribe_podcast",
            "description": (
                "Ingest, locally diarize, transcribe (~75x real-time on Apple Silicon MLX+CoreML or cross-platform faster-whisper, zero HF_TOKEN), "
                "and optionally synthesize 9-language bilingual notes for any Apple Podcasts, Spotify, YouTube, Xiaoyuzhou, Overcast, Pocket Casts, Substack, RSS URL, or local audio file."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "source": {
                        "type": "string",
                        "description": "Podcast episode URL (15+ platforms or RSS) or local audio file path.",
                    },
                    "llm": {
                        "type": "string",
                        "description": "LLM for structured note synthesis: 'none' (transcribe only), 'auto', 'ollama:<model>', etc. (default: 'auto').",
                        "default": "auto",
                    },
                    "target_lang": {
                        "type": "string",
                        "description": "Target language for bilingual notes: 'zh', 'en', 'ja', 'ko', 'es', 'fr', 'de', 'pt', or 'none' (default: 'zh').",
                        "default": "zh",
                    },
                    "asr_backend": {
                        "type": "string",
                        "description": "Local ASR backend: 'auto', 'mlx', or 'faster-whisper' (default: 'auto').",
                        "default": "auto",
                    },
                    "diarization_backend": {
                        "type": "string",
                        "description": "Speaker diarization backend: 'auto', 'senko', 'sherpa-onnx', or 'none' (default: 'auto').",
                        "default": "auto",
                    },
                },
                "required": ["source"],
                "additionalProperties": False,
            },
            "annotations": {
                "title": "Transcribe & Synthesize Podcast Episode",
                "readOnlyHint": False,
                "destructiveHint": False,
                "idempotentHint": True,
                "openWorldHint": True,
            },
        },
        {
            "name": "export_episode_notes",
            "description": (
                "Export a processed podcast episode into 10 local file targets (obsidian with YAML frontmatter, callouts, [[wiki-links]], "
                "and optional split-transcript subfolder; markdown, notion-md, readwise-csv, logseq, tana, anki, srt, vtt, html) "
                "or 2 networked API sync targets (notion-api, readwise-api — require configured API tokens and network connectivity)."
            ),
            "inputSchema": {
                "type": "object",
                "properties": {
                    "episode_id": {
                        "type": "string",
                        "description": "Episode ID or path to a processed episode folder.",
                    },
                    "formats": {
                        "type": "string",
                        "description": "Comma-separated export targets, e.g. 'obsidian,srt' or 'markdown,anki' (default: 'obsidian').",
                        "default": "obsidian",
                    },
                    "out_path": {
                        "type": "string",
                        "description": "Optional output file or directory path (e.g. your Obsidian vault Podcasts folder).",
                    },
                    "obsidian_split_transcript": {
                        "type": "boolean",
                        "description": "When exporting to Obsidian, write full verbatim turns to a companion Transcripts/<slug>-transcript.md note linked via [[wiki-link]] (default: false).",
                        "default": False,
                    },
                    "obsidian_transcript_dir": {
                        "type": "string",
                        "description": "Subfolder name for split Obsidian transcripts (default: 'Transcripts').",
                        "default": "Transcripts",
                    },
                },
                "required": ["episode_id"],
                "additionalProperties": False,
            },
            "annotations": {
                "title": "Export Episode Notes to Obsidian / Notion / PKM",
                "readOnlyHint": False,
                "destructiveHint": False,
                "idempotentHint": True,
                "openWorldHint": False,
            },
        },
    ]


class PodLocalMCPServer:
    """Zero-dependency JSON-RPC 2.0 MCP server over STDIO."""

    def __init__(self, episodes_dir: Path | str = "episodes") -> None:
        self.episodes_dir = Path(episodes_dir).expanduser().resolve()

    def _call_tool(self, name: str, arguments: Dict[str, Any]) -> Dict[str, Any]:
        from podcast_pipeline.cli import (
            _load_episode_data,
            export_episode_formats,
            parse_export_formats,
        )

        if name == "search_podcasts":
            from podcast_pipeline.feeds import preview_feed_episodes, search_podcasts

            feed_url = str(arguments.get("feed_url") or "").strip()
            query = str(arguments.get("query") or "").strip()
            country = str(arguments.get("country") or "us").strip() or "us"
            limit = max(1, min(25, int(arguments.get("limit") or 10)))

            if feed_url:
                return preview_feed_episodes(feed_url, limit=limit)
            if not query:
                raise ValueError("Provide either 'query' or 'feed_url'.")
            results = search_podcasts(query, country=country, limit=limit)
            return {"query": query, "country": country, "count": len(results), "results": results}

        if name == "list_episodes":
            limit = max(1, min(200, int(arguments.get("limit") or 25)))
            include_demo = bool(arguments.get("include_demo", False))
            items: List[Dict[str, Any]] = []
            dir_exists = self.episodes_dir.is_dir()
            points_to_single = dir_exists and (
                (self.episodes_dir / "notes.json").is_file()
                or (self.episodes_dir / "transcript_raw.json").is_file()
            )
            skipped_unreadable = 0
            if dir_exists:
                for child in sorted(self.episodes_dir.iterdir()):
                    if not child.is_dir():
                        continue
                    if not ((child / "notes.json").is_file() or (child / "transcript_raw.json").is_file()):
                        continue
                    try:
                        meta, notes, _ = _load_episode_data(child)
                    except Exception:
                        skipped_unreadable += 1
                        continue
                    ep_info = meta.get("episode") if isinstance(meta.get("episode"), dict) else {}
                    pod_info = meta.get("podcast") if isinstance(meta.get("podcast"), dict) else {}
                    summary_val = notes.get("summary")
                    if isinstance(summary_val, dict):
                        summary_preview = str(summary_val.get("primary") or summary_val.get("en") or summary_val.get("zh") or "")
                    else:
                        summary_preview = str(summary_val or "")
                    items.append(
                        {
                            "episode_id": str(meta.get("episode_id") or child.name),
                            "title": str(ep_info.get("title") or meta.get("title") or child.name),
                            "podcast": str(pod_info.get("title") or meta.get("podcast_title") or ""),
                            "published": str(ep_info.get("published") or meta.get("published") or ""),
                            "duration": str(ep_info.get("duration_human") or meta.get("duration") or ""),
                            "has_notes": (child / "notes.json").is_file(),
                            "summary_preview": summary_preview[:280],
                        }
                    )
                    if len(items) >= limit:
                        break

            used_demo_fallback = False
            if not items and include_demo:
                from podcast_pipeline.web.demo_data import get_demo_episodes

                used_demo_fallback = True
                for ep_id, (meta, notes) in get_demo_episodes().items():
                    ep_info = meta.get("episode") if isinstance(meta.get("episode"), dict) else {}
                    pod_info = meta.get("podcast") if isinstance(meta.get("podcast"), dict) else {}
                    items.append(
                        {
                            "episode_id": ep_id,
                            "title": str(ep_info.get("title") or ep_id),
                            "podcast": str(pod_info.get("title") or "Demo Podcast"),
                            "published": str(ep_info.get("published") or ""),
                            "duration": str(ep_info.get("duration_human") or ""),
                            "has_notes": True,
                            "is_demo": True,
                            "summary_preview": str(notes.get("summary") or "")[:280],
                        }
                    )
            return {
                "episodes_dir": str(self.episodes_dir),
                "episodes_dir_exists": dir_exists,
                "points_to_single_episode": points_to_single,
                "skipped_unreadable_count": skipped_unreadable,
                "using_demo_fallback": used_demo_fallback,
                "count": len(items),
                "episodes": items,
            }

        if name == "get_episode_notes":
            ep_dir = _resolve_episode_dir(self.episodes_dir, str(arguments.get("episode_id") or ""))
            include_transcript = bool(arguments.get("include_transcript", False))
            max_turns = max(1, min(1000, int(arguments.get("max_turns") or 80)))
            meta, notes, fallback_t = _load_episode_data(ep_dir)
            payload: Dict[str, Any] = {
                "episode_id": str(meta.get("episode_id") or ep_dir.name),
                "metadata": meta,
                "summary": notes.get("summary"),
                "takeaways": notes.get("takeaways") or [],
                "qa": notes.get("qa") or [],
                "keywords": notes.get("keywords") or [],
                "highlights": notes.get("highlights") or [],
                "mindmap": notes.get("mindmap"),
                "chapters": notes.get("chapters") or [],
            }
            if include_transcript:
                turns = notes.get("turns") or notes.get("transcript") or fallback_t or []
                payload["turns_total"] = len(turns)
                payload["turns"] = turns[:max_turns]
            return payload

        if name == "ask_podcast_library":
            from podcast_pipeline.synthesize import ask_episode, ask_library

            question = str(arguments.get("question") or "").strip()
            if not question:
                raise ValueError("'question' must be non-empty.")
            episode_id = str(arguments.get("episode_id") or "").strip()
            llm = str(arguments.get("llm") or "auto").strip() or "auto"
            top_k = max(1, min(20, int(arguments.get("top_k") or 6)))

            if episode_id:
                ep_dir = _resolve_episode_dir(self.episodes_dir, episode_id)
                meta, notes, fallback_t = _load_episode_data(ep_dir)
                res = ask_episode(meta, notes, question, llm=llm, top_k=top_k, fallback_transcript=fallback_t)
                res["scope"] = "episode"
                res["episode_id"] = str(meta.get("episode_id") or ep_dir.name)
                return res

            loaded: List[Dict[str, Any]] = []
            if self.episodes_dir.is_dir():
                for child in sorted(self.episodes_dir.iterdir()):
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
            return ask_library(loaded, question, llm=llm, top_k=top_k)

        if name == "transcribe_podcast":
            from podcast_pipeline.ingest import ingest_episode
            from podcast_pipeline.synthesize import SynthesisError, synthesize_episode
            from podcast_pipeline.transcribe import run_transcription_pipeline

            source = str(arguments.get("source") or "").strip()
            if not source:
                raise ValueError("'source' URL or audio file path is required.")
            llm = str(arguments.get("llm") or "auto").strip() or "auto"
            target_lang = str(arguments.get("target_lang") or "zh").strip() or "zh"
            asr_backend = str(arguments.get("asr_backend") or "auto").strip() or "auto"
            diarization_backend = str(arguments.get("diarization_backend") or "auto").strip() or "auto"

            self.episodes_dir.mkdir(parents=True, exist_ok=True)
            meta = ingest_episode(source, output_root=str(self.episodes_dir), skip_download=False)
            ep_dir = self.episodes_dir / meta.episode_id
            run_transcription_pipeline(
                ep_dir,
                asr_backend=asr_backend,
                diarization_backend=diarization_backend,
                prefer_rss_transcript=True,
                verbose=True,
            )
            synthesized = False
            synth_warning: Optional[str] = None
            if llm.lower() != "none":
                try:
                    synthesize_episode(ep_dir, llm=llm, target_lang=target_lang, verbose=True)
                    synthesized = True
                except SynthesisError as exc:
                    synth_warning = str(exc)

            result: Dict[str, Any] = {
                "status": "ok",
                "episode_id": meta.episode_id,
                "episode_dir": str(ep_dir),
                "title": meta.episode.title,
                "synthesized": synthesized,
            }
            if synth_warning:
                result["synthesis_warning"] = synth_warning
            return result

        if name == "export_episode_notes":
            ep_dir = _resolve_episode_dir(self.episodes_dir, str(arguments.get("episode_id") or ""))
            raw_formats = str(arguments.get("formats") or "obsidian")
            formats = parse_export_formats(raw_formats)
            if not formats:
                raise ValueError("Specify at least one valid export format in 'formats'.")
            out_path = arguments.get("out_path")
            split_tr = bool(arguments.get("obsidian_split_transcript", False))
            tr_dir = str(arguments.get("obsidian_transcript_dir") or "Transcripts")
            exports = export_episode_formats(
                str(ep_dir),
                formats,
                out_path=str(out_path) if out_path else None,
                obsidian_split_transcript=split_tr,
                obsidian_transcript_dir=tr_dir,
            )
            return {"status": "ok", "episode_id": ep_dir.name, "exports": exports}

        raise KeyError(f"Unknown tool: {name}")

    def handle_message(self, msg: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        """Process a single JSON-RPC 2.0 request or notification."""
        method = msg.get("method")
        msg_id = msg.get("id")
        is_notification = "id" not in msg

        if method == "initialize":
            params = msg.get("params") or {}
            requested_version = str(params.get("protocolVersion") or DEFAULT_PROTOCOL_VERSION)
            negotiated = (
                requested_version
                if requested_version in SUPPORTED_PROTOCOL_VERSIONS
                else DEFAULT_PROTOCOL_VERSION
            )
            return {
                "jsonrpc": "2.0",
                "id": msg_id,
                "result": {
                    "protocolVersion": negotiated,
                    "capabilities": {
                        "tools": {"listChanged": False},
                    },
                    "serverInfo": {
                        "name": "podlocal",
                        "version": __version__,
                    },
                    "instructions": (
                        "PodLocal MCP server for local-first podcast discovery, speaker-diarized transcription "
                        "(Apple Silicon MLX + CoreML or faster-whisper), timestamp-cited Q&A, and Obsidian/Notion/PKM export."
                    ),
                },
            }

        if is_notification or (isinstance(method, str) and method.startswith("notifications/")):
            return None

        if method == "ping":
            return {"jsonrpc": "2.0", "id": msg_id, "result": {}}

        if method == "tools/list":
            return {
                "jsonrpc": "2.0",
                "id": msg_id,
                "result": {"tools": get_mcp_tools()},
            }

        if method == "resources/list":
            return {"jsonrpc": "2.0", "id": msg_id, "result": {"resources": []}}

        if method == "prompts/list":
            return {"jsonrpc": "2.0", "id": msg_id, "result": {"prompts": []}}

        if method == "tools/call":
            params = msg.get("params") or {}
            tool_name = str(params.get("name") or "")
            arguments = params.get("arguments") or {}
            if not isinstance(arguments, dict):
                return {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "error": {"code": -32602, "message": "Tool 'arguments' must be a JSON object."},
                }
            known_names = {t["name"] for t in get_mcp_tools()}
            if tool_name not in known_names:
                return {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "error": {"code": -32602, "message": f"Unknown tool: {tool_name}"},
                }
            try:
                # Redirect any pipeline stdout progress prints to stderr so STDIO JSON-RPC stays clean
                with contextlib.redirect_stdout(sys.stderr):
                    payload = self._call_tool(tool_name, arguments)
                text = json.dumps(payload, ensure_ascii=False, indent=2)
                return {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {
                        "content": [{"type": "text", "text": text}],
                        "isError": False,
                    },
                }
            except Exception as exc:
                return {
                    "jsonrpc": "2.0",
                    "id": msg_id,
                    "result": {
                        "content": [{"type": "text", "text": f"Error executing {tool_name}: {exc}"}],
                        "isError": True,
                    },
                }

        return {
            "jsonrpc": "2.0",
            "id": msg_id,
            "error": {"code": -32601, "message": f"Method not found: {method}"},
        }


def serve_stdio(
    episodes_dir: Path | str = "episodes",
    stdin: Optional[BinaryIO] = None,
    stdout: Optional[BinaryIO] = None,
) -> int:
    """Run the MCP server loop over STDIO (supports both newline-delimited JSON and Content-Length framing)."""
    server = PodLocalMCPServer(episodes_dir=episodes_dir)
    in_stream = stdin if stdin is not None else sys.stdin.buffer
    out_stream = stdout if stdout is not None else sys.stdout.buffer

    while True:
        first_line = in_stream.readline()
        if not first_line:
            break

        stripped = first_line.strip()
        if not stripped:
            continue

        use_content_length = False
        if stripped.lower().startswith(b"content-length:"):
            use_content_length = True
            length = int(stripped.split(b":", 1)[1].strip())
            # Consume remaining headers until blank line
            while True:
                hdr = in_stream.readline()
                if not hdr or hdr in (b"\r\n", b"\n"):
                    break
            raw_body = in_stream.read(length)
        else:
            raw_body = stripped

        try:
            message = json.loads(raw_body.decode("utf-8"))
        except json.JSONDecodeError as exc:
            err_resp = {
                "jsonrpc": "2.0",
                "id": None,
                "error": {"code": -32700, "message": f"Parse error: {exc}"},
            }
            encoded = json.dumps(err_resp, ensure_ascii=False).encode("utf-8")
            out_stream.write(encoded + b"\n")
            out_stream.flush()
            continue

        if isinstance(message, list):
            responses = [r for item in message if isinstance(item, dict) for r in [server.handle_message(item)] if r is not None]
            if not responses:
                continue
            out_payload: Any = responses
        elif isinstance(message, dict):
            resp = server.handle_message(message)
            if resp is None:
                continue
            out_payload = resp
        else:
            continue

        encoded = json.dumps(out_payload, ensure_ascii=False).encode("utf-8")
        if use_content_length:
            header = f"Content-Length: {len(encoded)}\r\n\r\n".encode("ascii")
            out_stream.write(header + encoded)
        else:
            out_stream.write(encoded + b"\n")
        out_stream.flush()

    return 0


def build_mcp_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="podlocal-mcp",
        description="Run the PodLocal Model Context Protocol (MCP) STDIO server.",
    )
    parser.add_argument(
        "--episodes-dir",
        default=os.environ.get("PODLOCAL_EPISODES_DIR", "episodes"),
        help="Local episodes library directory (default: $PODLOCAL_EPISODES_DIR or ./episodes).",
    )
    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = build_mcp_arg_parser().parse_args(argv)
    return serve_stdio(episodes_dir=args.episodes_dir)


if __name__ == "__main__":
    raise SystemExit(main())
