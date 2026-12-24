"""Reusable multi-platform podcast ingestion module (stdlib-only core).

Supported sources:
- Xiaoyuzhou (小宇宙): episode URLs (with ?s= share-token stripping, __NEXT_DATA__,
  JSON-LD/OG fallbacks, shownotes speaker & chapter extraction, resumable audio download)
- Apple Podcasts: episode & show URLs via public iTunes Lookup API + RSS fallback
- Direct RSS / Atom feeds: pure stdlib XML parser (RSS 2.0 + iTunes + Podcasting 2.0)
- Spotify: public oEmbed/OG metadata -> iTunes Search -> RSS fuzzy matching (no DRM bypass)
- YouTube: yt-dlp subprocess wrapper (when yt-dlp is installed)
- Local audio/video files: direct probe via ffprobe or macOS built-in afinfo

CLI usage:
    python -m podcast_pipeline.ingest <url_or_path> [--skip-download] [--dry-run]
"""

from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
from difflib import SequenceMatcher
from email.utils import parsedate_to_datetime
import hashlib
from html import unescape
from html.parser import HTMLParser
import json
import mimetypes
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
from typing import Any, Callable, Dict, List, Optional, Tuple
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlencode, urljoin, urlparse, urlunparse
from urllib.request import Request, urlopen
import xml.etree.ElementTree as ET

from podcast_pipeline.feeds import FeedError, validate_public_feed_url
from podcast_pipeline.schema import (
    AudioInfo,
    EpisodeInfo,
    EpisodeMetadata,
    LanguageInfo,
    PodcastInfo,
    ShownoteChapter,
    SpeakerInfo,
    format_timestamp,
    parse_timestamp,
    utc_now_iso,
)

DEFAULT_USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36"
)
DEFAULT_OUTPUT_ROOT = Path(__file__).resolve().parents[2] / "episodes"
CST = timezone(timedelta(hours=8))

LOCAL_MEDIA_EXTENSIONS = {".mp3", ".m4a", ".wav", ".flac", ".ogg", ".aac", ".opus", ".mp4", ".webm"}
SHORT_URL_HOSTS = {"xyzfm.link", "apple.co", "spotify.link", "spoti.fi", "bit.ly", "t.co", "tinyurl.com"}

MIME_TO_EXT = {
    "audio/mpeg": "mp3",
    "audio/mp3": "mp3",
    "audio/mp4": "m4a",
    "audio/x-m4a": "m4a",
    "audio/aac": "aac",
    "audio/wav": "wav",
    "audio/x-wav": "wav",
    "audio/ogg": "ogg",
    "audio/opus": "opus",
    "audio/webm": "webm",
    "audio/flac": "flac",
}


class IngestionError(RuntimeError):
    """Raised when an episode cannot be fetched, resolved, or downloaded."""


DIRECT_AUDIO_EXTENSIONS = (".mp3", ".m4a", ".aac", ".ogg", ".opus", ".wav", ".flac")
MEDIA_DOWNLOAD_HEADERS = {
    "User-Agent": DEFAULT_USER_AGENT,
    "Accept": "audio/*,video/*;q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
}


def is_direct_audio_url(url: str) -> bool:
    """True when the URL path ends with a known audio extension (query strings ignored)."""
    path = urlparse(url).path.lower()
    return path.endswith(DIRECT_AUDIO_EXTENSIONS)


def probe_remote_content_type(url: str, timeout: int = 15) -> str:
    """Return the lowercase base Content-Type for url via HEAD (falling back to a 1-byte GET)."""
    for method, extra in (("HEAD", {}), ("GET", {"Range": "bytes=0-0"})):
        try:
            req = Request(url, headers={**MEDIA_DOWNLOAD_HEADERS, **extra}, method=method)
            with urlopen(req, timeout=timeout) as resp:
                ctype = (resp.headers.get("Content-Type") or "").split(";")[0].strip().lower()
                if ctype:
                    return ctype
        except (HTTPError, URLError, TimeoutError, OSError, ValueError):
            continue
    return ""


def _looks_like_html(head: bytes) -> bool:
    sniff = head.lstrip()[:512].lower()
    return sniff.startswith((b"<!doctype html", b"<html", b"<head", b"<?xml")) or b"<html" in sniff


def validate_downloaded_audio(path: Path, content_type: str = "", url: str = "") -> None:
    """Raise IngestionError if a downloaded "audio" file is actually an HTML/text page."""
    ctype = (content_type or "").split(";")[0].strip().lower()
    with open(path, "rb") as f:
        head = f.read(2048)
    if ctype.startswith("text/") or ctype in ("application/xhtml+xml",) or _looks_like_html(head):
        challenge = any(tok in head.lower() for tok in (b"just a moment", b"cf-chl", b"challenge", b"captcha"))
        reason = "a bot-protection challenge page" if challenge else "an HTML/text page"
        raise IngestionError(
            f"Audio download from {url or path} returned {reason} instead of audio "
            f"(Content-Type: {ctype or 'unknown'}). Try downloading the file locally and passing "
            "the local path, or use the podcast's RSS feed URL."
        )


# ---------------------------------------------------------------------------
# HTML & Text Helpers
# ---------------------------------------------------------------------------


class _HTMLTextExtractor(HTMLParser):
    """Convert HTML shownotes to clean readable plain text / Markdown lines."""

    def __init__(self) -> None:
        super().__init__()
        self._parts: List[str] = []

    def handle_starttag(self, tag: str, attrs: List[Tuple[str, Optional[str]]]) -> None:
        t = tag.lower()
        if t in ("br",):
            self._parts.append("\n")
        elif t in ("p", "div", "section", "h1", "h2", "h3", "h4"):
            if self._parts and not self._parts[-1].endswith("\n"):
                self._parts.append("\n")
        elif t == "li":
            if self._parts and not self._parts[-1].endswith("\n"):
                self._parts.append("\n")
            self._parts.append("- ")

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() in ("p", "div", "li", "ul", "ol", "h1", "h2", "h3", "h4"):
            if self._parts and not self._parts[-1].endswith("\n"):
                self._parts.append("\n")

    def handle_data(self, data: str) -> None:
        if data:
            self._parts.append(data)

    def get_text(self) -> str:
        raw = "".join(self._parts)
        raw = re.sub(r"\r\n?", "\n", raw)
        raw = re.sub(r"\n{3,}", "\n\n", raw)
        return raw.strip()


def html_to_text(html_str: str) -> str:
    if not html_str:
        return ""
    parser = _HTMLTextExtractor()
    parser.feed(html_str)
    parser.close()
    return unescape(parser.get_text())


def extract_url_from_text(raw_input: str) -> str:
    """Extract the first HTTP(S) URL from pasted share text, or return stripped path."""
    text = raw_input.strip()
    if not text:
        raise IngestionError("Empty input provided.")
    # If it looks like an existing local path, return as-is.
    if not re.match(r"^https?://", text, re.I):
        expanded = Path(text).expanduser()
        if expanded.exists():
            return str(expanded.resolve())
    m = re.search(r"https?://[^\s<>\"'\]）】》]+", text)
    if m:
        return m.group(0).rstrip(".,;!?。，；！？")
    return text


def _http_get_bytes(
    url: str,
    headers: Optional[Dict[str, str]] = None,
    timeout: int = 30,
    retries: int = 3,
) -> Tuple[bytes, Dict[str, str], str]:
    req_headers = {"User-Agent": DEFAULT_USER_AGENT, "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"}
    if headers:
        req_headers.update(headers)
    last_err: Optional[Exception] = None
    for attempt in range(retries):
        try:
            req = Request(url, headers=req_headers)
            with urlopen(req, timeout=timeout) as resp:
                data = resp.read()
                resp_headers = {k.lower(): v for k, v in resp.headers.items()}
                final_url = resp.geturl()
                return data, resp_headers, final_url
        except HTTPError as exc:
            last_err = exc
            if exc.code in (400, 401, 403, 404, 410):
                raise IngestionError(f"HTTP {exc.code} fetching {url}: {exc.reason}") from exc
        except (URLError, TimeoutError, OSError) as exc:
            last_err = exc
        if attempt + 1 < retries:
            time.sleep(1.5 * (2**attempt))
    raise IngestionError(f"Failed to fetch {url} after {retries} attempts: {last_err}") from last_err


def _http_get_text(url: str, headers: Optional[Dict[str, str]] = None, timeout: int = 30) -> Tuple[str, Dict[str, str], str]:
    data, resp_headers, final_url = _http_get_bytes(url, headers=headers, timeout=timeout)
    return data.decode("utf-8", errors="replace"), resp_headers, final_url


def _http_get_json(url: str, headers: Optional[Dict[str, str]] = None, timeout: int = 30) -> Any:
    text, _, _ = _http_get_text(url, headers=headers, timeout=timeout)
    return json.loads(text)


def expand_short_url(url: str) -> str:
    """Resolve shortener URLs (e.g. xyzfm.link, apple.co, spotify.link) via HTTP redirect."""
    parsed = urlparse(url)
    host = (parsed.hostname or "").lower()
    if host not in SHORT_URL_HOSTS:
        return url
    try:
        req = Request(url, headers={"User-Agent": DEFAULT_USER_AGENT}, method="HEAD")
        with urlopen(req, timeout=15) as resp:
            return resp.geturl()
    except Exception:
        try:
            _, _, final_url = _http_get_bytes(url, timeout=15, retries=1)
            return final_url
        except Exception:
            return url


def canonicalize_url(url: str) -> str:
    """Normalize supported platform URLs and strip tracking / sharer tokens."""
    parsed = urlparse(url.strip())
    host = (parsed.hostname or "").lower()
    path = parsed.path

    # Xiaoyuzhou: strip ?s=<base64_sharer_uid> and all query params
    if "xiaoyuzhoufm.com" in host:
        m = re.search(r"/episode/([a-fA-F0-9]{16,32})", path)
        if m:
            return f"https://www.xiaoyuzhoufm.com/episode/{m.group(1)}"
        m_pod = re.search(r"/podcast/([a-fA-F0-9]{16,32})", path)
        if m_pod:
            return f"https://www.xiaoyuzhoufm.com/podcast/{m_pod.group(1)}"

    # Apple Podcasts: preserve ?i=<episode_id>, drop tracking params
    if host == "podcasts.apple.com":
        qs = parse_qs(parsed.query)
        kept = {"i": qs["i"][0]} if "i" in qs and qs["i"] else {}
        return urlunparse(("https", host, path.rstrip("/"), "", urlencode(kept), ""))

    # YouTube: normalize to https://www.youtube.com/watch?v=<video_id>
    if host in ("youtu.be", "www.youtu.be"):
        vid = path.strip("/").split("/")[0]
        if vid:
            return f"https://www.youtube.com/watch?v={vid}"
    if host in ("youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"):
        qs = parse_qs(parsed.query)
        if "v" in qs and qs["v"]:
            return f"https://www.youtube.com/watch?v={qs['v'][0]}"
        m_yt = re.match(r"^/(?:live|shorts|embed)/([A-Za-z0-9_-]{6,20})", path)
        if m_yt:
            return f"https://www.youtube.com/watch?v={m_yt.group(1)}"

    # Spotify: strip ?si=...
    if host == "open.spotify.com":
        return urlunparse(("https", host, path.rstrip("/"), "", "", ""))

    # Generic: strip utm_* params
    if parsed.query:
        qs = parse_qs(parsed.query, keep_blank_values=False)
        cleaned = {
            k: v
            for k, v in qs.items()
            if not k.lower().startswith("utm_") and k.lower() not in ("si", "fbclid", "gclid")
        }
        return urlunparse((parsed.scheme, parsed.netloc, path, parsed.params, urlencode(cleaned, doseq=True), ""))
    return urlunparse((parsed.scheme, parsed.netloc, path, parsed.params, "", ""))


WEB_PODCAST_PLATFORMS = (
    "overcast",
    "pocket_casts",
    "castro",
    "substack",
    "transistor",
    "buzzsprout",
    "podbean",
    "castbox",
    "snipd",
    "web_episode",
)


def detect_platform(raw_input: str) -> Tuple[str, str]:
    """Return (platform, normalized_target) for a URL, pasted share copy, or local path."""
    target = extract_url_from_text(raw_input)
    local_candidate = Path(target).expanduser()
    if not re.match(r"^https?://", target, re.I):
        if local_candidate.exists() and local_candidate.is_file():
            return "local", str(local_candidate.resolve())
        raise IngestionError(f"Input is neither a valid HTTP(S) URL nor an existing local file: {raw_input}")

    target = expand_short_url(target)
    canonical = canonicalize_url(target)
    parsed = urlparse(canonical)
    host = (parsed.hostname or "").lower()
    path = parsed.path.lower()

    if "xiaoyuzhoufm.com" in host:
        return "xiaoyuzhou", canonical
    if host == "podcasts.apple.com":
        return "apple_podcasts", canonical
    if host in ("youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be", "music.youtube.com"):
        return "youtube", canonical
    if host == "open.spotify.com":
        return "spotify", canonical
    if is_direct_audio_url(canonical):
        return "direct_audio", canonical
    # Direct RSS/Atom feeds take priority over host-based web episode matching
    if any(tok in path for tok in (".xml", ".rss", "/feed", "/rss")) or host.startswith(("feeds.", "rss.")):
        return "rss", canonical
    if host == "overcast.fm" or host.endswith(".overcast.fm"):
        return "overcast", canonical
    if host in ("pca.st", "pocketcasts.com", "www.pocketcasts.com", "play.pocketcasts.com"):
        return "pocket_casts", canonical
    if host == "castro.fm" or host.endswith(".castro.fm"):
        return "castro", canonical
    if host == "substack.com" or host.endswith(".substack.com"):
        return "substack", canonical
    if host == "transistor.fm" or host.endswith(".transistor.fm"):
        return "transistor", canonical
    if host == "buzzsprout.com" or host.endswith(".buzzsprout.com"):
        return "buzzsprout", canonical
    if host == "podbean.com" or host.endswith(".podbean.com"):
        return "podbean", canonical
    if host == "castbox.fm" or host.endswith(".castbox.fm"):
        return "castbox", canonical
    if host == "snipd.com" or host.endswith(".snipd.com"):
        return "snipd", canonical
    if "feed" in host:
        return "rss", canonical
    # Generic web podcast episode auto-resolver (also detects XML feeds by content)
    return "web_episode", canonical


# ---------------------------------------------------------------------------
# Language, Speaker, and Chapter Parsing Heuristics
# ---------------------------------------------------------------------------


def detect_language_info(title: str, shownotes_text: str) -> LanguageInfo:
    """Heuristic language & code-switching detector from title + shownotes."""
    sample = f"{title}\n{shownotes_text}"
    cjk_chars = len(re.findall(r"[\u4e00-\u9fff]", sample))
    latin_words = re.findall(r"\b[A-Za-z][A-Za-z0-9&'.-]{1,}\b", sample)
    # Ignore common URL/email boilerplate tokens
    filtered_latin = [
        w
        for w in latin_words
        if w.lower()
        not in {
            "http",
            "https",
            "www",
            "com",
            "net",
            "org",
            "mailto",
            "bgm",
            "special",
            "guest",
            "youtube",
            "spotify",
            "bilibili",
            "podcast",
            "fm",
            "rss",
        }
    ]
    latin_chars = sum(len(w) for w in filtered_latin)

    if cjk_chars == 0 and latin_chars == 0:
        return LanguageInfo(primary="unknown")

    if cjk_chars >= 20:
        # Predominantly Chinese
        ratio = latin_chars / max(1, cjk_chars * 2 + latin_chars)
        is_bilingual = ratio >= 0.35
        has_cs = len(filtered_latin) >= 3
        sample_terms = []
        seen = set()
        for w in filtered_latin:
            if w.lower() not in seen and len(w) >= 2:
                seen.add(w.lower())
                sample_terms.append(w)
            if len(sample_terms) >= 6:
                break
        notes = (
            f"Mandarin Chinese with English terms ({', '.join(sample_terms)})."
            if sample_terms
            else "Mandarin Chinese."
        )
        return LanguageInfo(
            primary="zh-CN",
            is_bilingual=is_bilingual,
            has_code_switching=has_cs,
            notes=notes,
        )

    if latin_chars >= 20:
        has_cs = cjk_chars >= 5
        return LanguageInfo(
            primary="en",
            is_bilingual=cjk_chars >= 40,
            has_code_switching=has_cs,
            notes="English with occasional CJK terms." if has_cs else "English.",
        )

    return LanguageInfo(primary="zh-CN" if cjk_chars >= latin_chars else "en")


def extract_chapters_from_shownotes(shownotes_html: str = "", shownotes_text: str = "") -> List[ShownoteChapter]:
    """Extract timestamped chapters from Xiaoyuzhou HTML anchors or plain-text timestamps."""
    chapters: List[ShownoteChapter] = []
    seen_starts = set()

    if shownotes_html:
        for m in re.finditer(
            r'<a[^>]*class="[^"]*timestamp[^"]*"[^>]*data-timestamp="(\d+)"[^>]*>([^<]+)</a>\s*([^<\n]+)',
            shownotes_html,
        ):
            sec = int(m.group(1))
            ts_str = unescape(m.group(2)).strip()
            title = unescape(m.group(3)).strip().lstrip("-–—|·:： ")
            if title and sec not in seen_starts:
                seen_starts.add(sec)
                chapters.append(ShownoteChapter(start_seconds=sec, timestamp=ts_str, title=title))
        if chapters:
            return chapters

    text = shownotes_text or html_to_text(shownotes_html)
    ts_line_re = re.compile(
        r"^\s*(?:[\[\(（])?(\d{1,2}:\d{2}(?::\d{2})?)(?:[\]\)）])?\s*[-–—|·:：]?\s+(.+?)\s*$"
    )
    for line in text.splitlines():
        m = ts_line_re.match(line)
        if not m:
            continue
        ts_str = m.group(1)
        title = m.group(2).strip()
        # Skip lines that look like clock times without chapter context
        if len(title) < 2:
            continue
        sec = parse_timestamp(ts_str)
        if sec not in seen_starts:
            seen_starts.add(sec)
            chapters.append(ShownoteChapter(start_seconds=sec, timestamp=ts_str, title=title))
    return chapters


def extract_speakers_from_shownotes(
    shownotes_text: str,
    podcasters: Optional[List[Dict[str, Any]]] = None,
) -> List[SpeakerInfo]:
    """Parse host/guest names & bios from Chinese or English podcast shownotes."""
    speakers: List[SpeakerInfo] = []
    seen_names = set()
    lines = [ln.strip() for ln in shownotes_text.splitlines()]

    def _add_speaker(role: str, raw_entry: str) -> None:
        cleaned = raw_entry.strip().lstrip("-•*· ").strip()
        if not cleaned or len(cleaned) > 160:
            return
        # Split "Name，Title" or "Name, Title" or "Name - Title" or "Name（Title）"
        m_split = re.match(r"^([^，,（(—\-|｜:：]{1,30})(?:[，,（(—\-|｜:：]\s*(.+?)[）)]?)?$", cleaned)
        if m_split:
            name = m_split.group(1).strip()
            title = m_split.group(2).strip().rstrip("）)") if m_split.group(2) else None
        else:
            name = cleaned
            title = None
        if not name or name.lower() in seen_names:
            return
        seen_names.add(name.lower())
        handle = None
        if role == "host" and podcasters:
            for p in podcasters:
                nick = (p.get("nickname") or "").strip()
                if nick and (name in nick or nick in name):
                    handle = nick
                    break
        speakers.append(SpeakerInfo(role=role, name=name, title=title, platform_handle=handle))

    # Section-header style: 【主播】 / 【嘉宾】 / 【主持】
    section_re = re.compile(r"^[【\[]?(主播|主持|主持人|嘉宾|对谈嘉宾|特邀嘉宾|Host|Hosts|Guest|Guests)[】\]]?[：:]?\s*(.*)$", re.I)
    other_header_re = re.compile(r"^[【\[].+[】\]]$|^(?:你将听到|时间轴|延伸阅读|后期|运营|剪辑|BGM|参考|联系|收听渠道|Shownotes)", re.I)

    active_role: Optional[str] = None
    for ln in lines:
        if not ln:
            active_role = None
            continue
        m_sec = section_re.match(ln)
        if m_sec:
            label = m_sec.group(1).lower()
            rest = m_sec.group(2).strip()
            active_role = "host" if any(k in label for k in ("主播", "主持", "host")) else "guest"
            if rest:
                # Could be inline like "主播：麻花 / 嘉宾：吕昌福"
                for part in re.split(r"[、/]", rest):
                    _add_speaker(active_role, part)
                active_role = None
            continue
        if other_header_re.match(ln):
            active_role = None
            continue
        if active_role:
            # Stop if line looks like a timestamp
            if re.match(r"^\d{1,2}:\d{2}", ln):
                active_role = None
                continue
            _add_speaker(active_role, ln)

    # Fireside / RSS trailing "Special Guest: Name."
    for m_sg in re.finditer(r"(?im)^Special Guests?:\s*(.+?)\.?\s*$", shownotes_text):
        for part in re.split(r"[,&、]| and ", m_sg.group(1)):
            if part.strip():
                _add_speaker("guest", part.strip())

    # Fallback to platform podcasters if no host extracted
    if not any(s.role == "host" for s in speakers) and podcasters:
        for p in podcasters:
            nick = (p.get("nickname") or "").strip()
            if nick and nick.lower() not in seen_names:
                seen_names.add(nick.lower())
                speakers.append(
                    SpeakerInfo(role="host", name=nick, title=(p.get("bio") or None), platform_handle=nick)
                )
    return speakers


# ---------------------------------------------------------------------------
# Audio Download & Media Probing
# ---------------------------------------------------------------------------


def infer_audio_extension(url: Optional[str], mime_type: Optional[str]) -> str:
    if mime_type:
        base_mime = mime_type.split(";")[0].strip().lower()
        if base_mime in MIME_TO_EXT:
            return MIME_TO_EXT[base_mime]
    if url:
        path = urlparse(url).path.lower()
        for ext in (".mp3", ".m4a", ".wav", ".flac", ".ogg", ".opus", ".aac", ".webm", ".mp4"):
            if path.endswith(ext):
                return ext.lstrip(".")
    if mime_type:
        guessed = mimetypes.guess_extension(mime_type.split(";")[0].strip())
        if guessed:
            return guessed.lstrip(".")
    return "mp3"


def probe_audio_file(audio_path: Path) -> Dict[str, Any]:
    """Probe local audio metadata using ffprobe (if installed) or macOS afinfo."""
    info: Dict[str, Any] = {
        "local_path": str(audio_path.resolve()),
        "local_size_bytes": audio_path.stat().st_size,
        "format": audio_path.suffix.lstrip(".").lower() or None,
    }

    ffprobe = shutil.which("ffprobe")
    if ffprobe:
        try:
            proc = subprocess.run(
                [
                    ffprobe,
                    "-v",
                    "quiet",
                    "-print_format",
                    "json",
                    "-show_format",
                    "-show_streams",
                    str(audio_path),
                ],
                capture_output=True,
                text=True,
                check=True,
                timeout=30,
            )
            payload = json.loads(proc.stdout)
            fmt = payload.get("format", {})
            streams = [s for s in payload.get("streams", []) if s.get("codec_type") == "audio"]
            st = streams[0] if streams else {}
            if st.get("channels"):
                info["channels"] = int(st["channels"])
            if st.get("sample_rate"):
                info["sample_rate_hz"] = int(st["sample_rate"])
            bitrate = st.get("bit_rate") or fmt.get("bit_rate")
            if bitrate:
                info["bitrate_bps"] = int(bitrate)
            if fmt.get("duration"):
                info["measured_duration_seconds"] = round(float(fmt["duration"]), 2)
            if st.get("codec_name"):
                info["format"] = st["codec_name"]
            return info
        except Exception:
            pass

    afinfo = shutil.which("afinfo") or ("/usr/bin/afinfo" if Path("/usr/bin/afinfo").exists() else None)
    if afinfo:
        try:
            proc = subprocess.run(
                [afinfo, str(audio_path)],
                capture_output=True,
                text=True,
                check=True,
                timeout=30,
            )
            out = proc.stdout
            m_df = re.search(r"Data format:\s*(\d+)\s*ch,\s*(\d+)\s*Hz", out)
            if m_df:
                info["channels"] = int(m_df.group(1))
                info["sample_rate_hz"] = int(m_df.group(2))
            m_dur = re.search(r"estimated duration:\s*([0-9.]+)\s*sec", out)
            if m_dur:
                info["measured_duration_seconds"] = round(float(m_dur.group(1)), 2)
            m_br = re.search(r"bit rate:\s*(\d+)\s*bits per second", out)
            if m_br:
                info["bitrate_bps"] = int(m_br.group(1))
        except Exception:
            pass

    return info


def download_audio_resumable(
    url: str,
    dest_path: Path,
    expected_size: Optional[int] = None,
    retries: int = 3,
    timeout: int = 60,
) -> Path:
    """Stream-download audio atomically to dest_path with HTTP Range resume support."""
    dest_path.parent.mkdir(parents=True, exist_ok=True)

    # Skip if already fully downloaded
    if dest_path.exists() and dest_path.stat().st_size > 0:
        if expected_size is None or dest_path.stat().st_size == expected_size:
            return dest_path

    part_path = dest_path.with_suffix(dest_path.suffix + ".part")
    last_err: Optional[Exception] = None

    for attempt in range(retries):
        existing = part_path.stat().st_size if part_path.exists() else 0
        headers = dict(MEDIA_DOWNLOAD_HEADERS)
        if existing > 0:
            headers["Range"] = f"bytes={existing}-"
        try:
            req = Request(url, headers=headers)
            with urlopen(req, timeout=timeout) as resp:
                status = getattr(resp, "status", 200)
                resp_ctype = resp.headers.get("Content-Type") or ""
                mode = "ab" if (existing > 0 and status == 206) else "wb"
                with open(part_path, mode) as out_f:
                    while True:
                        chunk = resp.read(256 * 1024)
                        if not chunk:
                            break
                        out_f.write(chunk)
            if part_path.stat().st_size == 0:
                raise IngestionError(f"Downloaded 0 bytes from {url}")
            try:
                validate_downloaded_audio(part_path, resp_ctype, url)
            except IngestionError:
                part_path.unlink(missing_ok=True)
                raise
            os.replace(part_path, dest_path)
            return dest_path
        except HTTPError as exc:
            last_err = exc
            if exc.code == 416 and part_path.exists():
                # Range not satisfiable -> restart fresh
                part_path.unlink(missing_ok=True)
            elif exc.code in (401, 403, 404, 410):
                raise IngestionError(f"HTTP {exc.code} downloading audio {url}") from exc
        except (URLError, TimeoutError, OSError) as exc:
            last_err = exc
        if attempt + 1 < retries:
            time.sleep(2.0 * (2**attempt))

    raise IngestionError(f"Failed downloading audio from {url}: {last_err}") from last_err


def _find_existing_audio(episode_dir: Path) -> Optional[Path]:
    if not episode_dir.exists():
        return None
    for ext in ("mp3", "m4a", "wav", "flac", "ogg", "opus", "aac", "webm", "mp4"):
        p = episode_dir / f"audio.{ext}"
        if p.exists() and p.stat().st_size > 0:
            return p
    return None


def _write_shownotes_md(meta: EpisodeMetadata, shownotes_text: str, out_path: Path) -> Path:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    audio_summary = "N/A"
    if meta.audio.local_path:
        fname = Path(meta.audio.local_path).name
        size_mb = (meta.audio.local_size_bytes or 0) / (1024 * 1024)
        kbps = int((meta.audio.bitrate_bps or 0) / 1000)
        khz = (meta.audio.sample_rate_hz or 0) / 1000
        parts = [f"`{fname}`"]
        details = []
        if meta.audio.format:
            details.append(meta.audio.format.upper())
        if kbps:
            details.append(f"{kbps} kbps")
        if khz:
            ch = "stereo" if meta.audio.channels == 2 else (f"{meta.audio.channels}ch" if meta.audio.channels else "")
            details.append(f"{khz:g} kHz {ch}".strip())
        if size_mb > 0:
            details.append(f"{size_mb:.1f} MB")
        audio_summary = f"{parts[0]} ({', '.join(details)})" if details else parts[0]

    pub_display = meta.episode.pub_date_cst or meta.episode.pub_date_utc or "Unknown"
    if meta.episode.pub_date_cst and meta.episode.pub_date_utc:
        pub_display = f"{meta.episode.pub_date_cst} (`{meta.episode.pub_date_utc}`)"

    show_label = meta.podcast.title
    if meta.podcast.author and meta.podcast.author != meta.podcast.title:
        show_label = f"{meta.podcast.title} ({meta.podcast.author})"

    lines = [
        f"# {meta.episode.title}",
        "",
        f"- **播客 / Show**: {show_label}",
        f"- **发布时间 / Published**: {pub_display}",
        f"- **时长 / Duration**: {meta.episode.duration_formatted} ({meta.episode.duration_seconds}s)",
        f"- **语言 / Language**: {meta.language.primary}" + (f" ({meta.language.notes})" if meta.language.notes else ""),
        f"- **链接 / URL**: {meta.canonical_url}",
        f"- **音频 / Audio**: {audio_summary}",
        "",
        "---",
        "",
        "## Shownotes",
        "",
        shownotes_text.strip(),
        "",
    ]
    out_path.write_text("\n".join(lines), encoding="utf-8")
    return out_path


def _parse_iso_to_cst(iso_str: Optional[str]) -> Tuple[Optional[str], Optional[str]]:
    if not iso_str:
        return None, None
    try:
        dt = datetime.fromisoformat(iso_str.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        utc_str = dt.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
        cst_str = dt.astimezone(CST).isoformat()
        return utc_str, cst_str
    except Exception:
        return iso_str, None


# ---------------------------------------------------------------------------
# Platform Ingestor 1: Xiaoyuzhou (小宇宙)
# ---------------------------------------------------------------------------


def _parse_xiaoyuzhou_html(html: str, canonical_url: str) -> Tuple[EpisodeMetadata, str]:
    """Parse Xiaoyuzhou episode HTML via __NEXT_DATA__ with JSON-LD & OG fallbacks."""
    m_eid = re.search(r"/episode/([a-fA-F0-9]{16,32})", canonical_url)
    fallback_eid = m_eid.group(1) if m_eid else hashlib.sha256(canonical_url.encode()).hexdigest()[:16]

    m_next = re.search(r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if m_next:
        next_data = json.loads(m_next.group(1))
        page_props = next_data.get("props", {}).get("pageProps", {})
        ep = page_props.get("episode")
        if ep:
            pod = ep.get("podcast") or {}
            eid = str(ep.get("eid") or fallback_eid)
            pid = ep.get("pid") or pod.get("pid")
            canon = f"https://www.xiaoyuzhoufm.com/episode/{eid}"
            pod_url = f"https://www.xiaoyuzhoufm.com/podcast/{pid}" if pid else None

            pub_utc = ep.get("pubDate")
            _, pub_cst = _parse_iso_to_cst(pub_utc)
            duration_sec = int(ep.get("duration") or 0)

            pay_type = ep.get("payType")
            is_private = bool(ep.get("isPrivateMedia", False))
            enclosure_url = (ep.get("enclosure") or {}).get("url") or (
                (ep.get("media") or {}).get("source") or {}
            ).get("url")
            if (pay_type and pay_type != "FREE") or is_private:
                if not enclosure_url:
                    raise IngestionError(
                        f"Xiaoyuzhou episode {eid} is paid/private (payType={pay_type}, isPrivateMedia={is_private}) "
                        "and exposes no public audio URL."
                    )

            shownotes_html = ep.get("shownotes") or ""
            shownotes_text = (ep.get("description") or "").strip() or html_to_text(shownotes_html)

            podcasters = [
                {
                    "uid": p.get("uid"),
                    "nickname": p.get("nickname"),
                    "bio": p.get("bio") or "",
                    "ip_loc": p.get("ipLoc"),
                }
                for p in (pod.get("podcasters") or [])
                if isinstance(p, dict)
            ]

            ep_image = ep.get("image") or {}
            pod_image = pod.get("image") or {}
            cover_url = ep_image.get("picUrl") or pod_image.get("picUrl")
            cover_dims = (
                {
                    "width": ep_image.get("width"),
                    "height": ep_image.get("height"),
                    "format": ep_image.get("format"),
                }
                if ep_image.get("width")
                else None
            )

            media = ep.get("media") or {}
            mime_type = media.get("mimeType")
            audio_ext = infer_audio_extension(enclosure_url, mime_type)

            meta = EpisodeMetadata(
                source_platform="xiaoyuzhou",
                episode_id=eid,
                podcast_id=pid,
                canonical_url=canon,
                podcast_url=pod_url,
                podcast=PodcastInfo(
                    title=str(pod.get("title") or ""),
                    author=pod.get("author"),
                    brief=pod.get("brief"),
                    description=pod.get("description"),
                    sync_mode=pod.get("syncMode"),
                    episode_count=pod.get("episodeCount"),
                    subscription_count=pod.get("subscriptionCount"),
                    cover_url=pod_image.get("picUrl"),
                    podcasters=podcasters,
                ),
                episode=EpisodeInfo(
                    title=str(ep.get("title") or ""),
                    pub_date_utc=pub_utc,
                    pub_date_cst=pub_cst,
                    duration_seconds=duration_sec,
                    duration_formatted=format_timestamp(duration_sec),
                    status=ep.get("status"),
                    pay_type=pay_type,
                    is_private_media=is_private,
                    is_transcript_enabled=bool(ep.get("isTranscriptEnabled", False)),
                    cover_url=cover_url,
                    cover_dimensions=cover_dims,
                    labels=[l.get("name") for l in (ep.get("labels") or []) if isinstance(l, dict) and l.get("name")],
                    stats={
                        "play_count": ep.get("playCount"),
                        "clap_count": ep.get("clapCount"),
                        "comment_count": ep.get("commentCount"),
                        "favorite_count": ep.get("favoriteCount"),
                    },
                ),
                language=detect_language_info(str(ep.get("title") or ""), shownotes_text),
                speakers_from_shownotes=extract_speakers_from_shownotes(shownotes_text, podcasters),
                chapters_from_shownotes=extract_chapters_from_shownotes(shownotes_html, shownotes_text),
                audio=AudioInfo(
                    url=enclosure_url,
                    mime_type=mime_type,
                    expected_size_bytes=media.get("size"),
                    format=audio_ext,
                ),
            )
            return meta, shownotes_text

    # Fallback: JSON-LD + OpenGraph meta tags
    og = {}
    for m_og in re.finditer(r'<meta[^>]+property="(og:[^"]+)"[^>]+content="([^"]*)"', html, re.I):
        og[m_og.group(1)] = unescape(m_og.group(2))
    ld_data: Dict[str, Any] = {}
    m_ld = re.search(r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>', html, re.S)
    if m_ld:
        try:
            ld_data = json.loads(m_ld.group(1))
        except Exception:
            ld_data = {}

    title = ld_data.get("name") or og.get("og:title") or ""
    audio_url = og.get("og:audio")
    if not title and not audio_url:
        raise IngestionError(f"Could not extract Xiaoyuzhou episode metadata from {canonical_url}")

    shownotes_text = ld_data.get("description") or og.get("og:description") or ""
    pub_utc, pub_cst = _parse_iso_to_cst(ld_data.get("datePublished"))
    # Parse ISO-8601 duration like PT55M or PT1H12M30S
    dur_sec = 0
    tr = str(ld_data.get("timeRequired") or "")
    m_tr = re.match(r"PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?", tr)
    if m_tr:
        dur_sec = int(m_tr.group(1) or 0) * 3600 + int(m_tr.group(2) or 0) * 60 + int(m_tr.group(3) or 0)

    meta = EpisodeMetadata(
        source_platform="xiaoyuzhou",
        episode_id=fallback_eid,
        canonical_url=canonical_url,
        podcast=PodcastInfo(title="", cover_url=og.get("og:image")),
        episode=EpisodeInfo(
            title=title,
            pub_date_utc=pub_utc,
            pub_date_cst=pub_cst,
            duration_seconds=dur_sec,
            duration_formatted=format_timestamp(dur_sec),
            cover_url=og.get("og:image"),
        ),
        language=detect_language_info(title, shownotes_text),
        speakers_from_shownotes=extract_speakers_from_shownotes(shownotes_text),
        chapters_from_shownotes=extract_chapters_from_shownotes("", shownotes_text),
        audio=AudioInfo(url=audio_url, format=infer_audio_extension(audio_url, None)),
    )
    return meta, shownotes_text


def ingest_xiaoyuzhou(
    url: str,
    output_root: Path = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    canon = canonicalize_url(url)
    if "/podcast/" in canon and "/episode/" not in canon:
        # Resolve latest episode from podcast page __NEXT_DATA__
        html, _, _ = _http_get_text(canon)
        m_next = re.search(r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
        if not m_next:
            raise IngestionError(f"Unable to parse Xiaoyuzhou podcast page: {canon}")
        data = json.loads(m_next.group(1))
        pod = data.get("props", {}).get("pageProps", {}).get("podcast", {})
        episodes = pod.get("episodes") or []
        if not episodes or not episodes[0].get("eid"):
            raise IngestionError(f"No episodes found on Xiaoyuzhou podcast page: {canon}")
        canon = f"https://www.xiaoyuzhoufm.com/episode/{episodes[0]['eid']}"

    html, _, _ = _http_get_text(canon)
    meta, shownotes_text = _parse_xiaoyuzhou_html(html, canon)
    return _finalize_episode(meta, shownotes_text, output_root, skip_download=skip_download, dry_run=dry_run)


# ---------------------------------------------------------------------------
# Platform Ingestor 2: Direct RSS / Atom Feeds
# ---------------------------------------------------------------------------


def _local_tag(tag: str) -> str:
    return tag.split("}", 1)[-1].lower() if "}" in tag else tag.lower()


def _find_child_text(elem: ET.Element, *names: str) -> Optional[str]:
    targets = {n.lower() for n in names}
    for child in elem:
        if _local_tag(child.tag) in targets and child.text and child.text.strip():
            return child.text.strip()
    return None


def _parse_rss_xml(
    xml_text: str,
    feed_url: str,
    episode_index: int = 0,
    guid: Optional[str] = None,
    title_match: Optional[str] = None,
    source_platform: str = "rss",
) -> Tuple[EpisodeMetadata, str]:
    try:
        root = ET.fromstring(xml_text)
    except ET.ParseError as exc:
        raise IngestionError(f"Invalid RSS XML from {feed_url}: {exc}") from exc

    channel = None
    for child in root:
        if _local_tag(child.tag) == "channel":
            channel = child
            break
    if channel is None:
        raise IngestionError(f"RSS feed missing <channel> element: {feed_url}")

    show_title = _find_child_text(channel, "title") or ""
    show_author = _find_child_text(channel, "author", "managingeditor")
    show_desc = _find_child_text(channel, "description", "summary")
    show_lang = _find_child_text(channel, "language")
    show_cover = None
    for child in channel:
        lt = _local_tag(child.tag)
        if lt == "image":
            show_cover = child.attrib.get("href") or _find_child_text(child, "url")
            if show_cover:
                break

    items = [c for c in channel if _local_tag(c.tag) == "item"]
    if not items:
        raise IngestionError(f"No <item> episodes found in RSS feed: {feed_url}")

    chosen: Optional[ET.Element] = None
    if guid:
        for it in items:
            if (_find_child_text(it, "guid") or "") == guid:
                chosen = it
                break
    if chosen is None and title_match:
        target_norm = title_match.strip().lower()
        best_score = 0.0
        for it in items:
            t = (_find_child_text(it, "title") or "").strip().lower()
            if target_norm in t:
                chosen = it
                break
            score = SequenceMatcher(None, target_norm, t).ratio()
            if score > best_score:
                best_score = score
                chosen = it
        if best_score < 0.5 and chosen is not None and target_norm not in (_find_child_text(chosen, "title") or "").lower():
            raise IngestionError(f"No episode matching '{title_match}' in RSS feed {feed_url} (best similarity {best_score:.2f})")
    if chosen is None:
        if episode_index < 0 or episode_index >= len(items):
            raise IngestionError(f"Episode index {episode_index} out of range (feed has {len(items)} items)")
        chosen = items[episode_index]

    ep_title = _find_child_text(chosen, "title") or "Untitled Episode"
    ep_guid = _find_child_text(chosen, "guid") or ""
    ep_link = _find_child_text(chosen, "link") or feed_url
    ep_pub_raw = _find_child_text(chosen, "pubdate")
    ep_dur_raw = _find_child_text(chosen, "duration") or "0"
    ep_dur_sec = parse_timestamp(ep_dur_raw)

    pub_utc: Optional[str] = None
    pub_cst: Optional[str] = None
    if ep_pub_raw:
        try:
            dt = parsedate_to_datetime(ep_pub_raw)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            pub_utc = dt.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
            pub_cst = dt.astimezone(CST).isoformat()
        except Exception:
            pub_utc = ep_pub_raw

    enclosure_url = None
    enclosure_type = None
    enclosure_len = None
    ep_cover = None
    persons: List[SpeakerInfo] = []
    shownotes_html = ""
    shownotes_desc = ""
    transcript_candidates: List[Tuple[int, str, str]] = []

    def _transcript_rank(t_url: str, mime: str) -> int:
        lu = t_url.lower()
        lm = mime.lower()
        if "json" in lm or lu.endswith(".json"):
            return 4
        if "vtt" in lm or lu.endswith(".vtt"):
            return 3
        if "srt" in lm or "subrip" in lm or lu.endswith(".srt"):
            return 3
        if "text/plain" in lm or lu.endswith(".txt"):
            return 1
        if "html" in lm:
            return 0
        return 2

    for child in chosen:
        lt = _local_tag(child.tag)
        if lt == "enclosure" and child.attrib.get("url"):
            enclosure_url = child.attrib["url"]
            enclosure_type = child.attrib.get("type")
            try:
                enclosure_len = int(child.attrib["length"]) if child.attrib.get("length") else None
            except ValueError:
                enclosure_len = None
        elif lt == "transcript" and child.attrib.get("url"):
            t_url = child.attrib["url"].strip()
            if t_url.lower().startswith(("http://", "https://")):
                t_mime = (child.attrib.get("type") or "").strip().lower()
                transcript_candidates.append((_transcript_rank(t_url, t_mime), t_url, t_mime))
        elif lt == "image" and child.attrib.get("href"):
            ep_cover = child.attrib["href"]
        elif lt == "encoded" and child.text:
            shownotes_html = child.text
        elif lt == "description" and child.text:
            shownotes_desc = child.text
        elif lt == "person" and child.text and child.text.strip():
            role_attr = (child.attrib.get("role") or "speaker").lower()
            role = "host" if "host" in role_attr else ("guest" if "guest" in role_attr else "speaker")
            persons.append(SpeakerInfo(role=role, name=child.text.strip()))

    if not enclosure_url:
        raise IngestionError(f"RSS episode '{ep_title}' has no <enclosure url=...>")

    shownotes_text = html_to_text(shownotes_html or shownotes_desc)
    speakers = persons or extract_speakers_from_shownotes(shownotes_text)
    chapters = extract_chapters_from_shownotes(shownotes_html, shownotes_text)

    id_seed = ep_guid or enclosure_url
    episode_id = f"{source_platform}_{hashlib.sha256(id_seed.encode('utf-8')).hexdigest()[:16]}"

    lang_info = detect_language_info(ep_title, shownotes_text)
    if lang_info.primary == "unknown" and show_lang:
        lang_info.primary = show_lang

    meta = EpisodeMetadata(
        source_platform=source_platform,
        episode_id=episode_id,
        canonical_url=canonicalize_url(ep_link) if ep_link.startswith("http") else feed_url,
        podcast_url=feed_url,
        podcast=PodcastInfo(
            title=show_title,
            author=show_author,
            description=html_to_text(show_desc or "") if show_desc else None,
            cover_url=show_cover,
            feed_url=feed_url,
        ),
        episode=EpisodeInfo(
            title=ep_title,
            pub_date_utc=pub_utc,
            pub_date_cst=pub_cst,
            duration_seconds=ep_dur_sec,
            duration_formatted=format_timestamp(ep_dur_sec),
            is_transcript_enabled=bool(transcript_candidates),
            transcript_url=max(transcript_candidates, key=lambda x: x[0])[1] if transcript_candidates else None,
            transcript_type=(max(transcript_candidates, key=lambda x: x[0])[2] or None) if transcript_candidates else None,
            cover_url=ep_cover or show_cover,
        ),
        language=lang_info,
        speakers_from_shownotes=speakers,
        chapters_from_shownotes=chapters,
        audio=AudioInfo(
            url=enclosure_url,
            mime_type=enclosure_type,
            expected_size_bytes=enclosure_len,
            format=infer_audio_extension(enclosure_url, enclosure_type),
        ),
    )
    return meta, shownotes_text


def ingest_rss(
    feed_url: str,
    output_root: Path = DEFAULT_OUTPUT_ROOT,
    episode_index: int = 0,
    guid: Optional[str] = None,
    title_match: Optional[str] = None,
    skip_download: bool = False,
    dry_run: bool = False,
    source_platform: str = "rss",
) -> Tuple[EpisodeMetadata, str]:
    xml_text, _, final_url = _http_get_text(feed_url)
    meta, shownotes_text = _parse_rss_xml(
        xml_text,
        feed_url=final_url,
        episode_index=episode_index,
        guid=guid,
        title_match=title_match,
        source_platform=source_platform,
    )
    return _finalize_episode(meta, shownotes_text, output_root, skip_download=skip_download, dry_run=dry_run)


# ---------------------------------------------------------------------------
# Platform Ingestor 3: Apple Podcasts (iTunes Lookup API + RSS fallback)
# ---------------------------------------------------------------------------


def ingest_apple_podcasts(
    url: str,
    output_root: Path = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    canon = canonicalize_url(url)
    parsed = urlparse(canon)
    m_show = re.search(r"/id(\d+)", parsed.path)
    if not m_show:
        raise IngestionError(f"Could not find Apple Podcasts show ID (id<digits>) in URL: {url}")
    show_id = m_show.group(1)
    qs = parse_qs(parsed.query)
    episode_id = qs["i"][0] if "i" in qs and qs["i"] else None

    path_parts = [p for p in parsed.path.split("/") if p]
    country = path_parts[0].lower() if path_parts and len(path_parts[0]) == 2 else "us"

    lookup_url = (
        f"https://itunes.apple.com/lookup?id={show_id}&country={country}"
        f"&media=podcast&entity=podcastEpisode&limit=200"
    )
    payload = _http_get_json(lookup_url)
    results = payload.get("results") or []
    if not results and country != "us":
        payload = _http_get_json(
            f"https://itunes.apple.com/lookup?id={show_id}&country=us&media=podcast&entity=podcastEpisode&limit=200"
        )
        results = payload.get("results") or []
    if not results:
        raise IngestionError(f"Apple iTunes Lookup API returned no results for show id{show_id}")

    show_rec = next((r for r in results if r.get("kind") == "podcast" or r.get("wrapperType") == "track"), results[0])
    episodes = [r for r in results if r.get("wrapperType") == "podcastEpisode"]
    feed_url = show_rec.get("feedUrl")

    ep_rec = None
    if episode_id:
        ep_rec = next((r for r in episodes if str(r.get("trackId")) == str(episode_id)), None)
    elif episodes:
        ep_rec = episodes[0]

    if ep_rec and ep_rec.get("episodeUrl"):
        title = str(ep_rec.get("trackName") or "")
        shownotes_text = str(ep_rec.get("description") or "").strip()
        dur_sec = int(round((ep_rec.get("trackTimeMillis") or 0) / 1000.0))
        pub_utc, pub_cst = _parse_iso_to_cst(ep_rec.get("releaseDate"))
        audio_url = ep_rec["episodeUrl"]
        ext = ep_rec.get("episodeFileExtension") or infer_audio_extension(audio_url, ep_rec.get("episodeContentType"))
        ep_key = f"apple_{ep_rec.get('trackId') or show_id}"

        meta = EpisodeMetadata(
            source_platform="apple_podcasts",
            episode_id=ep_key,
            podcast_id=str(show_id),
            canonical_url=canon,
            podcast_url=show_rec.get("collectionViewUrl"),
            podcast=PodcastInfo(
                title=str(show_rec.get("collectionName") or ""),
                author=show_rec.get("artistName"),
                cover_url=show_rec.get("artworkUrl600") or show_rec.get("artworkUrl100"),
                feed_url=feed_url,
            ),
            episode=EpisodeInfo(
                title=title,
                pub_date_utc=pub_utc,
                pub_date_cst=pub_cst,
                duration_seconds=dur_sec,
                duration_formatted=format_timestamp(dur_sec),
                cover_url=ep_rec.get("artworkUrl600") or show_rec.get("artworkUrl600"),
            ),
            language=detect_language_info(title, shownotes_text),
            speakers_from_shownotes=extract_speakers_from_shownotes(shownotes_text),
            chapters_from_shownotes=extract_chapters_from_shownotes("", shownotes_text),
            audio=AudioInfo(
                url=audio_url,
                mime_type=f"audio/{ext}" if ext else None,
                format=ext,
            ),
        )
        return _finalize_episode(meta, shownotes_text, output_root, skip_download=skip_download, dry_run=dry_run)

    # Fallback: resolve via RSS feed if episode > 200 items old or missing episodeUrl
    if not feed_url:
        raise IngestionError(
            f"Apple Podcasts show id{show_id} exposes no public RSS feedUrl and no downloadable episodeUrl "
            "(likely subscriber-only)."
        )
    title_hint = ep_rec.get("trackName") if ep_rec else None
    guid_hint = ep_rec.get("episodeGuid") if ep_rec else None
    return ingest_rss(
        feed_url,
        output_root=output_root,
        guid=guid_hint,
        title_match=title_hint,
        skip_download=skip_download,
        dry_run=dry_run,
        source_platform="apple_podcasts",
    )


# ---------------------------------------------------------------------------
# Platform Ingestor 4: Spotify (via Public oEmbed + iTunes Search -> RSS)
# ---------------------------------------------------------------------------


def ingest_spotify(
    url: str,
    output_root: Path = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    canon = canonicalize_url(url)
    if "/episode/" not in canon:
        raise IngestionError(f"Expected a Spotify episode URL (open.spotify.com/episode/<id>), got: {canon}")

    oembed = _http_get_json(f"https://open.spotify.com/oembed?url={canon}")
    ep_title = str(oembed.get("title") or "").strip()

    # Fetch public HTML meta tags to discover the show name
    html, _, _ = _http_get_text(canon)
    m_title = re.search(r"<title>(.*?)</title>", html, re.S | re.I)
    page_title = unescape(m_title.group(1)).strip() if m_title else ""
    # Typical format: "<Episode Title> - <Show Name> | Podcast on Spotify"
    show_name = ""
    if " | " in page_title:
        left = page_title.split(" | ", 1)[0]
        if ep_title and left.startswith(ep_title):
            show_name = left[len(ep_title) :].lstrip(" -–—|").strip()
        elif " - " in left:
            show_name = left.rsplit(" - ", 1)[-1].strip()

    if not show_name and not ep_title:
        raise IngestionError(f"Could not extract episode/show title from public Spotify page: {canon}")

    search_term = show_name or ep_title
    search_url = (
        "https://itunes.apple.com/search?"
        + urlencode({"term": search_term, "media": "podcast", "entity": "podcast", "limit": 5})
    )
    search_res = _http_get_json(search_url).get("results") or []
    feed_url = next((r.get("feedUrl") for r in search_res if r.get("feedUrl")), None)
    if not feed_url:
        raise IngestionError(
            f"No public RSS feed found for Spotify show '{search_term}'. "
            "It may be a Spotify-exclusive show (DRM streams are not supported)."
        )

    return ingest_rss(
        feed_url,
        output_root=output_root,
        title_match=ep_title,
        skip_download=skip_download,
        dry_run=dry_run,
        source_platform="spotify",
    )


# ---------------------------------------------------------------------------
# Platform Ingestor 5: YouTube (via yt-dlp subprocess)
# ---------------------------------------------------------------------------


def ingest_youtube(
    url: str,
    output_root: Path = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    yt_dlp = shutil.which("yt-dlp")
    if not yt_dlp:
        raise IngestionError(
            "yt-dlp is not installed on PATH. Install it first (e.g. `uv tool install yt-dlp` or `brew install yt-dlp`)."
        )
    canon = canonicalize_url(url)
    proc = subprocess.run(
        [yt_dlp, "--dump-single-json", "--no-playlist", "--skip-download", canon],
        capture_output=True,
        text=True,
        timeout=90,
    )
    if proc.returncode != 0:
        raise IngestionError(f"yt-dlp metadata fetch failed: {proc.stderr.strip() or proc.stdout.strip()}")

    info = json.loads(proc.stdout)
    vid = str(info.get("id") or hashlib.sha256(canon.encode()).hexdigest()[:12])
    episode_id = f"yt_{vid}"
    title = str(info.get("title") or "")
    channel = str(info.get("channel") or info.get("uploader") or "")
    desc = str(info.get("description") or "").strip()
    dur_sec = int(info.get("duration") or 0)

    pub_utc: Optional[str] = None
    pub_cst: Optional[str] = None
    upload_date = str(info.get("upload_date") or "")
    if re.fullmatch(r"\d{8}", upload_date):
        dt = datetime.strptime(upload_date, "%Y%m%d").replace(tzinfo=timezone.utc)
        pub_utc = dt.isoformat().replace("+00:00", "Z")
        pub_cst = dt.astimezone(CST).isoformat()

    yt_chapters = [
        ShownoteChapter(
            start_seconds=int(c.get("start_time") or 0),
            timestamp=format_timestamp(float(c.get("start_time") or 0)),
            title=str(c.get("title") or ""),
        )
        for c in (info.get("chapters") or [])
        if c.get("title")
    ]
    chapters = yt_chapters or extract_chapters_from_shownotes("", desc)

    meta = EpisodeMetadata(
        source_platform="youtube",
        episode_id=episode_id,
        podcast_id=info.get("channel_id"),
        canonical_url=canon,
        podcast_url=info.get("channel_url"),
        podcast=PodcastInfo(title=channel, author=info.get("uploader"), cover_url=info.get("thumbnail")),
        episode=EpisodeInfo(
            title=title,
            pub_date_utc=pub_utc,
            pub_date_cst=pub_cst,
            duration_seconds=dur_sec,
            duration_formatted=format_timestamp(dur_sec),
            cover_url=info.get("thumbnail"),
            labels=list((info.get("tags") or [])[:10]),
            stats={
                "view_count": info.get("view_count"),
                "like_count": info.get("like_count"),
                "comment_count": info.get("comment_count"),
            },
        ),
        language=detect_language_info(title, desc),
        speakers_from_shownotes=extract_speakers_from_shownotes(desc),
        chapters_from_shownotes=chapters,
        audio=AudioInfo(url=canon),
    )

    episode_dir = output_root / episode_id
    if not dry_run:
        episode_dir.mkdir(parents=True, exist_ok=True)
        existing = _find_existing_audio(episode_dir)
        if not skip_download and not existing:
            dl = subprocess.run(
                [
                    yt_dlp,
                    "--no-playlist",
                    "-f",
                    "bestaudio[ext=m4a]/bestaudio[ext=webm]/bestaudio",
                    "-o",
                    str(episode_dir / "audio.%(ext)s"),
                    canon,
                ],
                capture_output=True,
                text=True,
                timeout=600,
            )
            if dl.returncode != 0:
                raise IngestionError(f"yt-dlp audio download failed: {dl.stderr.strip()}")
            existing = _find_existing_audio(episode_dir)
        if existing:
            _apply_probe_to_audio(meta.audio, probe_audio_file(existing))
        meta.save_json(episode_dir / "metadata.json")
        _write_shownotes_md(meta, desc, episode_dir / "shownotes.md")
    else:
        existing = _find_existing_audio(episode_dir)
        if existing:
            _apply_probe_to_audio(meta.audio, probe_audio_file(existing))

    return meta, desc


# ---------------------------------------------------------------------------
# Platform Ingestor 6: Local Audio / Video File
# ---------------------------------------------------------------------------


def ingest_local(
    file_path: str,
    output_root: Path = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    src = Path(file_path).expanduser().resolve()
    if not src.exists() or not src.is_file():
        raise IngestionError(f"Local audio file not found: {src}")
    ext = src.suffix.lower()
    if ext not in LOCAL_MEDIA_EXTENSIONS:
        raise IngestionError(f"Unsupported local media extension '{ext}': {src}")

    h = hashlib.sha256()
    with open(src, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    episode_id = f"local_{h.hexdigest()[:12]}"

    probe = probe_audio_file(src)
    dur_sec = int(round(probe.get("measured_duration_seconds") or 0))
    title = src.stem
    meta = EpisodeMetadata(
        source_platform="local",
        episode_id=episode_id,
        canonical_url=src.as_uri(),
        podcast=PodcastInfo(title="Local Audio"),
        episode=EpisodeInfo(
            title=title,
            duration_seconds=dur_sec,
            duration_formatted=format_timestamp(dur_sec),
        ),
        language=detect_language_info(title, ""),
        audio=AudioInfo(
            url=src.as_uri(),
            mime_type=mimetypes.guess_type(str(src))[0],
            expected_size_bytes=src.stat().st_size,
        ),
    )
    _apply_probe_to_audio(meta.audio, probe)

    episode_dir = output_root / episode_id
    if not dry_run:
        episode_dir.mkdir(parents=True, exist_ok=True)
        dest = episode_dir / f"audio{ext}"
        if not skip_download and not dest.exists():
            shutil.copy2(src, dest)
        if dest.exists():
            _apply_probe_to_audio(meta.audio, probe_audio_file(dest))
        meta.save_json(episode_dir / "metadata.json")
        _write_shownotes_md(meta, f"Imported local file: `{src}`", episode_dir / "shownotes.md")
    return meta, f"Imported local file: `{src}`"


# ---------------------------------------------------------------------------
# Universal International Web Podcast Episode Auto-Resolver
# (Overcast, Pocket Casts, Castro, Substack, Transistor, Buzzsprout, Podbean,
#  Castbox, Snipd, and generic JSON-LD / HTML5 <audio> / OG / RSS pages)
# ---------------------------------------------------------------------------

_ISO_DURATION_RE = re.compile(
    r"^P(?:(?P<days>\d+)D)?(?:T(?:(?P<hours>\d+)H)?(?:(?P<minutes>\d+)M)?(?:(?P<seconds>\d+(?:\.\d+)?)S)?)?$",
    re.IGNORECASE,
)


def _parse_iso8601_duration(value: Any) -> int:
    """Parse ISO-8601 duration (`PT1H23M45S`), `HH:MM:SS`, or numeric seconds into integer seconds."""
    if value is None or value == "":
        return 0
    if isinstance(value, (int, float)):
        return max(0, int(round(value)))
    raw = str(value).strip()
    m = _ISO_DURATION_RE.match(raw)
    if m and any(m.group(k) for k in ("days", "hours", "minutes", "seconds")):
        days = int(m.group("days") or 0)
        hours = int(m.group("hours") or 0)
        minutes = int(m.group("minutes") or 0)
        seconds = int(round(float(m.group("seconds") or 0)))
        return days * 86400 + hours * 3600 + minutes * 60 + seconds
    return parse_timestamp(raw)


def _strip_audio_fragment(url: str) -> str:
    """Strip `#t=123` playback fragments (e.g. Overcast / Castro) while keeping audio URL intact."""
    parts = urlparse(url.strip())
    return urlunparse((parts.scheme, parts.netloc, parts.path, parts.params, parts.query, ""))


def _extract_meta_tag_map(html: str) -> Dict[str, str]:
    """Extract `<meta property=... content=...>` and `<meta name=... content=...>` pairs."""
    tags: Dict[str, str] = {}
    for m in re.finditer(r"<meta\b([^>]+)>", html, re.IGNORECASE):
        attrs_raw = m.group(1)
        attrs: Dict[str, str] = {}
        for am in re.finditer(r'([a-zA-Z0-9_:-]+)\s*=\s*(?:"([^"]*)"|\'([^\']*)\')', attrs_raw):
            k = am.group(1).lower()
            v = unescape(am.group(2) if am.group(2) is not None else am.group(3)).strip()
            attrs[k] = v
        key = attrs.get("property") or attrs.get("name")
        val = attrs.get("content")
        if key and val and key.lower() not in tags:
            tags[key.lower()] = val
    return tags


def _iter_jsonld_objects(html: str) -> List[Dict[str, Any]]:
    """Parse all `<script type="application/ld+json">` objects, expanding lists and `@graph`."""
    found: List[Dict[str, Any]] = []
    for m in re.finditer(
        r'<script[^>]*type=["\']application/ld\+json["\'][^>]*>(.*?)</script>',
        html,
        re.IGNORECASE | re.DOTALL,
    ):
        raw = m.group(1).strip()
        if not raw:
            continue
        try:
            parsed = json.loads(raw)
        except ValueError:
            continue
        stack: List[Any] = [parsed]
        while stack:
            item = stack.pop()
            if isinstance(item, list):
                stack.extend(reversed(item))
            elif isinstance(item, dict):
                found.append(item)
                graph = item.get("@graph")
                if isinstance(graph, list):
                    stack.extend(reversed(graph))
    return found


def _jsonld_types(obj: Dict[str, Any]) -> set[str]:
    raw = obj.get("@type")
    if isinstance(raw, str):
        return {raw.lower()}
    if isinstance(raw, list):
        return {str(x).lower() for x in raw if x}
    return set()


def _extract_jsonld_url(val: Any) -> str:
    if isinstance(val, str) and val.strip():
        return val.strip()
    if isinstance(val, dict):
        for k in ("contentUrl", "url", "@id"):
            if isinstance(val.get(k), str) and val[k].strip():
                return val[k].strip()
    if isinstance(val, list):
        for item in val:
            u = _extract_jsonld_url(item)
            if u:
                return u
    return ""


def _parse_web_podcast_html(
    html: str,
    page_url: str,
    *,
    platform: str = "web_episode",
) -> Tuple[Optional[EpisodeMetadata], str, Optional[str]]:
    """Run the 4-layer HTML podcast extraction waterfall.

    Returns `(EpisodeMetadata | None, shownotes_text, discovered_rss_url | None)`:
    - Layer 1: JSON-LD `PodcastEpisode` / `AudioObject` / `Episode`
    - Layer 2: HTML5 `<audio src>` / `<source src>` / player `data-audio-url`
    - Layer 3: Open Graph `og:audio:secure_url` / `og:audio` / `twitter:player:stream`
    - Layer 4: Substack inline `podcast_url` + `<link rel="alternate" type="application/rss+xml">`
    """
    meta_tags = _extract_meta_tag_map(html)

    title = ""
    show_title = ""
    description = ""
    published = ""
    duration_sec = 0
    cover_url = ""
    audio_url = ""
    audio_mime = ""
    discovered_rss: Optional[str] = None

    # Layer 1: JSON-LD PodcastEpisode / AudioObject / Episode
    for obj in _iter_jsonld_objects(html):
        types = _jsonld_types(obj)
        if not (types & {"podcastepisode", "audioobject", "episode"}):
            continue
        if not title:
            title = str(obj.get("name") or obj.get("headline") or "").strip()
        if not show_title:
            series = obj.get("partOfSeries")
            if isinstance(series, dict):
                show_title = str(series.get("name") or "").strip()
                if not cover_url:
                    cover_url = _extract_jsonld_url(series.get("image"))
        if not description:
            description = str(obj.get("description") or "").strip()
        if not published:
            published = str(obj.get("datePublished") or "").strip()
        if not duration_sec and obj.get("duration"):
            duration_sec = _parse_iso8601_duration(obj.get("duration"))
        if not cover_url:
            cover_url = _extract_jsonld_url(obj.get("image"))
        if not audio_url:
            for key in ("associatedMedia", "audio", "enclosure"):
                candidate = _extract_jsonld_url(obj.get(key))
                if candidate:
                    audio_url = candidate
                    if isinstance(obj.get(key), dict) and obj[key].get("encodingFormat"):
                        audio_mime = str(obj[key]["encodingFormat"])
                    break
            if not audio_url and isinstance(obj.get("contentUrl"), str):
                audio_url = obj["contentUrl"].strip()

    # Layer 2: HTML5 <audio> & <source> & player data attributes
    if not audio_url:
        for m in re.finditer(r"<(?:audio|source)\b([^>]+)>", html, re.IGNORECASE):
            attrs_raw = m.group(1)
            src_m = re.search(r'\bsrc\s*=\s*(?:"([^"]+)"|\'([^\']+)\')', attrs_raw, re.IGNORECASE)
            if not src_m:
                continue
            src = unescape(src_m.group(1) or src_m.group(2)).strip()
            type_m = re.search(r'\btype\s*=\s*(?:"([^"]+)"|\'([^\']+)\')', attrs_raw, re.IGNORECASE)
            mime = unescape(type_m.group(1) or type_m.group(2)).strip().lower() if type_m else ""
            if m.group(0).lower().startswith("<audio") or mime.startswith("audio/") or re.search(
                r"\.(?:mp3|m4a|wav|ogg|opus|aac)(?:[?#]|$)", src, re.IGNORECASE
            ):
                audio_url = urljoin(page_url, src)
                audio_mime = mime or audio_mime
                break

    if not audio_url:
        for m in re.finditer(
            r'\bdata-(?:audio-url|enclosure-url|stream-url|src)\s*=\s*(?:"([^"]+)"|\'([^\']+)\')',
            html,
            re.IGNORECASE,
        ):
            src = unescape(m.group(1) or m.group(2)).strip()
            if src.startswith(("http://", "https://", "/")):
                audio_url = urljoin(page_url, src)
                break

    # Layer 3: Open Graph & Twitter meta tags
    if not audio_url:
        for k in ("og:audio:secure_url", "og:audio", "twitter:player:stream"):
            if meta_tags.get(k):
                audio_url = urljoin(page_url, meta_tags[k])
                break

    # Layer 4: Substack / inline JSON audio URLs + RSS <link rel="alternate">
    if not audio_url:
        for pat in (
            r'"podcast_url"\s*:\s*"(https?:\\?/\\?/[^"]+)"',
            r'"audio_url"\s*:\s*"(https?:\\?/\\?/[^"]+)"',
            r'"media_url"\s*:\s*"(https?:\\?/\\?/[^"]+\.(?:mp3|m4a|aac|ogg)[^"]*)"',
        ):
            m_sub = re.search(pat, html, re.IGNORECASE)
            if m_sub:
                audio_url = m_sub.group(1).replace("\\/", "/").strip()
                break

    for m_link in re.finditer(r"<link\b([^>]+)>", html, re.IGNORECASE):
        attrs_raw = m_link.group(1)
        rel_m = re.search(r'\brel\s*=\s*(?:"([^"]+)"|\'([^\']+)\')', attrs_raw, re.IGNORECASE)
        type_m = re.search(r'\btype\s*=\s*(?:"([^"]+)"|\'([^\']+)\')', attrs_raw, re.IGNORECASE)
        href_m = re.search(r'\bhref\s*=\s*(?:"([^"]+)"|\'([^\']+)\')', attrs_raw, re.IGNORECASE)
        if not (rel_m and type_m and href_m):
            continue
        rel_v = (rel_m.group(1) or rel_m.group(2)).lower()
        type_v = (type_m.group(1) or type_m.group(2)).lower()
        if "alternate" in rel_v and ("rss+xml" in type_v or "atom+xml" in type_v):
            discovered_rss = urljoin(page_url, unescape(href_m.group(1) or href_m.group(2)).strip())
            break

    # Fill metadata fallbacks from OG / <title>
    if not title:
        title = meta_tags.get("og:title") or meta_tags.get("twitter:title") or ""
    if not title:
        m_t = re.search(r"<title[^>]*>(.*?)</title>", html, re.IGNORECASE | re.DOTALL)
        if m_t:
            title = unescape(re.sub(r"\s+", " ", m_t.group(1))).strip()

    # Overcast commonly formats og:title as "Episode Title — Show Name"
    if platform == "overcast" and not show_title and " — " in title:
        ep_part, show_part = title.rsplit(" — ", 1)
        if ep_part.strip() and show_part.strip():
            title, show_title = ep_part.strip(), show_part.strip()
    if not show_title:
        show_title = meta_tags.get("og:site_name") or urlparse(page_url).hostname or ""

    if not description:
        description = meta_tags.get("og:description") or meta_tags.get("description") or ""
    if not cover_url:
        cover_url = meta_tags.get("og:image") or meta_tags.get("twitter:image") or ""
    if cover_url:
        cover_url = urljoin(page_url, cover_url)

    # Detect Substack subscriber-only paywall when no public audio URL exists
    if not audio_url and platform == "substack" and re.search(r'"audience"\s*:\s*"only_paid"', html):
        raise IngestionError(
            "This Substack podcast episode is subscriber-only (paywalled) and does not expose public audio. "
            "Use your personal private RSS URL from Substack or a downloaded local audio file instead."
        )

    shownotes_text = html_to_text(description) if "<" in description else description.strip()

    if not audio_url:
        return None, shownotes_text, discovered_rss

    clean_audio_url = _strip_audio_fragment(audio_url)
    canon = canonicalize_url(page_url)
    ep_hash = hashlib.sha1(canon.encode("utf-8")).hexdigest()[:12]
    prefix = re.sub(r"[^a-z0-9]+", "", platform.lower())[:8] or "web"
    episode_id = f"{prefix}_{ep_hash}"

    chapters = extract_chapters_from_shownotes(description, shownotes_text)
    speakers = extract_speakers_from_shownotes(shownotes_text)
    lang_info = detect_language_info(title, shownotes_text)

    meta = EpisodeMetadata(
        source_platform=platform,
        episode_id=episode_id,
        canonical_url=canon,
        podcast=PodcastInfo(
            title=show_title,
            cover_url=cover_url or None,
            feed_url=discovered_rss,
        ),
        episode=EpisodeInfo(
            title=title or episode_id,
            pub_date_utc=published or None,
            duration_seconds=duration_sec,
            duration_formatted=format_timestamp(duration_sec) if duration_sec else "00:00",
            cover_url=cover_url or None,
        ),
        language=lang_info,
        speakers_from_shownotes=speakers,
        chapters_from_shownotes=chapters,
        audio=AudioInfo(
            url=clean_audio_url,
            mime_type=audio_mime or None,
            format=infer_audio_extension(clean_audio_url, audio_mime or None),
        ),
    )
    return meta, shownotes_text, discovered_rss


def ingest_web_episode(
    url: str,
    *,
    platform: str = "web_episode",
    output_root: Path | str = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
    allow_private: bool = False,
    fetch_fn: Optional[Callable[[str], Tuple[str, Dict[str, str], str]]] = None,
) -> Tuple[EpisodeMetadata, str]:
    """Ingest a podcast episode from Overcast, Pocket Casts, Castro, Substack, or any web page."""
    try:
        safe_url = validate_public_feed_url(url, allow_private=allow_private)
    except FeedError as exc:
        raise IngestionError(str(exc)) from exc

    text, resp_headers, final_url = fetch_fn(safe_url) if fetch_fn is not None else _http_get_text(safe_url)
    stripped = text.lstrip()
    ctype = (resp_headers.get("content-type") or "").lower()

    # If the target URL actually returned an RSS/Atom XML feed, parse as RSS directly
    if stripped.startswith(("<?xml", "<rss", "<feed")) or "xml" in ctype:
        meta, shownotes = _parse_rss_xml(text, final_url or safe_url)
        return _finalize_episode(meta, shownotes, Path(output_root), skip_download=skip_download, dry_run=dry_run)

    meta, shownotes, discovered_rss = _parse_web_podcast_html(text, final_url or safe_url, platform=platform)
    if meta is not None:
        return _finalize_episode(meta, shownotes, Path(output_root), skip_download=skip_download, dry_run=dry_run)

    # Layer 4 fallback: follow <link rel="alternate" type="application/rss+xml"> and match episode
    if discovered_rss:
        try:
            safe_rss = validate_public_feed_url(discovered_rss, allow_private=allow_private)
        except FeedError as exc:
            raise IngestionError(f"Discovered RSS feed blocked: {exc}") from exc
        meta_tags = _extract_meta_tag_map(text)
        title_hint = meta_tags.get("og:title") or meta_tags.get("twitter:title") or None
        if fetch_fn is not None:
            rss_text, _, _ = fetch_fn(safe_rss)
            rss_meta, rss_notes = _parse_rss_xml(rss_text, safe_rss, title_match=title_hint)
            return _finalize_episode(rss_meta, rss_notes, Path(output_root), skip_download=skip_download, dry_run=dry_run)
        return ingest_rss(
            safe_rss,
            output_root=output_root,
            title_match=title_hint,
            skip_download=skip_download,
            dry_run=dry_run,
        )

    raise IngestionError(
        f"Could not find a public audio enclosure or RSS feed on {final_url or safe_url}. "
        "Try pasting the podcast's RSS feed URL, Apple Podcasts link, or a local audio file."
    )


# ---------------------------------------------------------------------------
# Finalization & Public Entry Point
# ---------------------------------------------------------------------------


def _apply_probe_to_audio(audio: AudioInfo, probe: Dict[str, Any]) -> None:
    audio.local_path = probe.get("local_path") or audio.local_path
    audio.local_size_bytes = probe.get("local_size_bytes") or audio.local_size_bytes
    audio.format = probe.get("format") or audio.format
    audio.channels = probe.get("channels") or audio.channels
    audio.sample_rate_hz = probe.get("sample_rate_hz") or audio.sample_rate_hz
    audio.bitrate_bps = probe.get("bitrate_bps") or audio.bitrate_bps
    audio.measured_duration_seconds = probe.get("measured_duration_seconds") or audio.measured_duration_seconds


def _finalize_episode(
    meta: EpisodeMetadata,
    shownotes_text: str,
    output_root: Path,
    skip_download: bool = False,
    dry_run: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    episode_dir = output_root / meta.episode_id
    ext = meta.audio.format or infer_audio_extension(meta.audio.url, meta.audio.mime_type)
    audio_dest = episode_dir / f"audio.{ext}"

    if not dry_run:
        episode_dir.mkdir(parents=True, exist_ok=True)
        existing = _find_existing_audio(episode_dir)
        if not skip_download:
            if not meta.audio.url:
                raise IngestionError(f"Episode {meta.episode_id} has no downloadable audio URL.")
            downloaded = download_audio_resumable(
                meta.audio.url,
                audio_dest,
                expected_size=meta.audio.expected_size_bytes,
            )
            _apply_probe_to_audio(meta.audio, probe_audio_file(downloaded))
        elif existing:
            _apply_probe_to_audio(meta.audio, probe_audio_file(existing))

        if meta.episode.duration_seconds == 0 and meta.audio.measured_duration_seconds:
            meta.episode.duration_seconds = int(round(meta.audio.measured_duration_seconds))
            meta.episode.duration_formatted = format_timestamp(meta.episode.duration_seconds)

        meta.fetched_at_utc = utc_now_iso()
        meta.save_json(episode_dir / "metadata.json")
        _write_shownotes_md(meta, shownotes_text, episode_dir / "shownotes.md")
    else:
        existing = _find_existing_audio(episode_dir)
        if existing:
            _apply_probe_to_audio(meta.audio, probe_audio_file(existing))

    return meta, shownotes_text


def ingest_direct_audio(
    url: str,
    output_root: Path | str = DEFAULT_OUTPUT_ROOT,
    skip_download: bool = False,
    dry_run: bool = False,
    allow_private: bool = False,
) -> Tuple[EpisodeMetadata, str]:
    """Ingest a direct media URL (e.g. https://cdn.example.com/episode.mp3) as the audio source."""
    try:
        safe_url = validate_public_feed_url(url, allow_private=allow_private)
    except FeedError as exc:
        raise IngestionError(str(exc)) from exc
    stem = Path(urlparse(safe_url).path).stem or "audio"
    title = stem
    episode_id = f"url_{hashlib.sha256(safe_url.encode('utf-8')).hexdigest()[:12]}"
    meta = EpisodeMetadata(
        source_platform="direct_audio",
        episode_id=episode_id,
        canonical_url=safe_url,
        podcast=PodcastInfo(title=urlparse(safe_url).hostname or "Direct Audio"),
        episode=EpisodeInfo(title=title, duration_seconds=0, duration_formatted=format_timestamp(0)),
        language=detect_language_info(title, ""),
        audio=AudioInfo(url=safe_url, mime_type=mimetypes.guess_type(urlparse(safe_url).path)[0]),
    )
    shownotes = f"Direct audio URL: <{safe_url}>"
    return _finalize_episode(meta, shownotes, Path(output_root), skip_download=skip_download, dry_run=dry_run)


def ingest_episode(
    raw_input: str,
    output_root: Path | str = DEFAULT_OUTPUT_ROOT,
    *,
    skip_download: bool = False,
    dry_run: bool = False,
    episode_index: int = 0,
    guid: Optional[str] = None,
    title_match: Optional[str] = None,
) -> EpisodeMetadata:
    """Ingest a podcast episode from any supported platform URL or local audio file."""
    root = Path(output_root)
    platform, target = detect_platform(raw_input)
    if platform == "web_episode" and probe_remote_content_type(target).startswith("audio/"):
        platform = "direct_audio"

    if platform == "xiaoyuzhou":
        meta, _ = ingest_xiaoyuzhou(target, output_root=root, skip_download=skip_download, dry_run=dry_run)
    elif platform == "apple_podcasts":
        meta, _ = ingest_apple_podcasts(target, output_root=root, skip_download=skip_download, dry_run=dry_run)
    elif platform == "rss":
        meta, _ = ingest_rss(
            target,
            output_root=root,
            episode_index=episode_index,
            guid=guid,
            title_match=title_match,
            skip_download=skip_download,
            dry_run=dry_run,
        )
    elif platform == "spotify":
        meta, _ = ingest_spotify(target, output_root=root, skip_download=skip_download, dry_run=dry_run)
    elif platform == "youtube":
        meta, _ = ingest_youtube(target, output_root=root, skip_download=skip_download, dry_run=dry_run)
    elif platform in WEB_PODCAST_PLATFORMS:
        meta, _ = ingest_web_episode(
            target,
            platform=platform,
            output_root=root,
            skip_download=skip_download,
            dry_run=dry_run,
        )
    elif platform == "direct_audio":
        meta, _ = ingest_direct_audio(target, output_root=root, skip_download=skip_download, dry_run=dry_run)
    elif platform == "local":
        meta, _ = ingest_local(target, output_root=root, skip_download=skip_download, dry_run=dry_run)
    else:
        raise IngestionError(f"Unsupported platform: {platform}")
    return meta


# ---------------------------------------------------------------------------
# CLI Entry Point
# ---------------------------------------------------------------------------


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Multi-platform podcast episode ingestor.")
    parser.add_argument("source", help="Episode URL, pasted mobile share text, RSS feed URL, or local audio path.")
    parser.add_argument(
        "--output-dir",
        default=str(DEFAULT_OUTPUT_ROOT),
        help=f"Root directory for episode artifacts (default: {DEFAULT_OUTPUT_ROOT})",
    )
    parser.add_argument("--skip-download", action="store_true", help="Fetch metadata/shownotes only; do not download audio.")
    parser.add_argument("--dry-run", action="store_true", help="Parse and print metadata without writing any files.")
    parser.add_argument("--episode-index", type=int, default=0, help="RSS item index when ingesting a feed URL (default: 0).")
    parser.add_argument("--guid", default=None, help="Match specific RSS episode GUID.")
    parser.add_argument("--title-match", default=None, help="Match RSS episode by title substring/fuzzy match.")
    parser.add_argument("--json", action="store_true", dest="as_json", help="Output full EpisodeMetadata as JSON.")
    args = parser.parse_args(argv)

    try:
        meta = ingest_episode(
            args.source,
            output_root=args.output_dir,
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
        speakers_str = ", ".join(f"{s.name} ({s.role})" for s in meta.speakers_from_shownotes) or "None detected"
        print(f"[{meta.source_platform}] {meta.podcast.title} — {meta.episode.title}")
        print(f"  Episode ID : {meta.episode_id}")
        print(f"  Canonical  : {meta.canonical_url}")
        print(f"  Published  : {meta.episode.pub_date_cst or meta.episode.pub_date_utc}")
        print(f"  Duration   : {meta.episode.duration_formatted} ({meta.episode.duration_seconds}s)")
        print(f"  Language   : {meta.language.primary} (code_switching={meta.language.has_code_switching})")
        print(f"  Speakers   : {speakers_str}")
        print(f"  Chapters   : {len(meta.chapters_from_shownotes)} extracted from shownotes")
        print(f"  Audio URL  : {meta.audio.url}")
        if meta.audio.local_path:
            print(f"  Local Audio: {meta.audio.local_path} ({meta.audio.local_size_bytes} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
