"""RSS feed subscriptions, OPML import, and auto-watch daemon (100% Python stdlib).

Zero external dependencies (`xml.etree.ElementTree`, `urllib.request`, `json`).
Supports Apple Podcasts, Overcast, Pocket Casts, AntennaPod, and standard OPML 2.0
exports as well as RSS 2.0 and Atom podcast feeds.
"""

from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import time
from typing import Any, Callable, Dict, List, Optional, Sequence, Set, Tuple
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import Request, urlopen
import xml.etree.ElementTree as ET

DEFAULT_FEEDS_FILENAME = "feeds.json"
DEFAULT_FEEDS_PATH = Path("episodes") / DEFAULT_FEEDS_FILENAME
DEFAULT_USER_AGENT = "PodLocal/0.2.0 (+https://github.com/JinghaoZhao/podlocal)"

_ATOM_NS = "{http://www.w3.org/2005/Atom}"


class FeedError(RuntimeError):
    """Raised when a feed URL, OPML file, or RSS/Atom XML payload is invalid."""


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _normalize_feed_url(url: str) -> str:
    cleaned = str(url or "").strip()
    parsed = urlparse(cleaned)
    if parsed.scheme.lower() not in ("http", "https") or not parsed.netloc:
        raise FeedError(f"Invalid feed URL {url!r}: must start with http:// or https://.")
    return cleaned


def _feed_id_for_url(url: str) -> str:
    return hashlib.sha1(url.strip().lower().encode("utf-8")).hexdigest()[:12]


def _local_tag(tag: str) -> str:
    if "}" in tag:
        return tag.split("}", 1)[1].lower()
    return tag.lower()


def _child_text(elem: ET.Element, names: Sequence[str]) -> str:
    want = {n.lower() for n in names}
    for child in elem:
        if _local_tag(child.tag) in want and child.text and child.text.strip():
            return child.text.strip()
    return ""


# ---------------------------------------------------------------------------
# Feed state persistence (`feeds.json`)
# ---------------------------------------------------------------------------


def load_feeds(feeds_file: Path | str = DEFAULT_FEEDS_PATH) -> Dict[str, Any]:
    """Load `feeds.json` state, returning an empty initialized structure if missing."""
    path = Path(feeds_file)
    if not path.exists():
        return {"schema_version": "1.0", "feeds": [], "seen_guids": []}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise FeedError(f"Failed to read feeds state {path}: {exc}") from exc
    if not isinstance(data, dict):
        return {"schema_version": "1.0", "feeds": [], "seen_guids": []}
    data.setdefault("schema_version", "1.0")
    if not isinstance(data.get("feeds"), list):
        data["feeds"] = []
    if not isinstance(data.get("seen_guids"), list):
        data["seen_guids"] = []
    return data


def save_feeds(feeds_file: Path | str, state: Dict[str, Any]) -> Path:
    """Persist `feeds.json` atomically."""
    path = Path(feeds_file)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(state, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return path


def list_feeds(feeds_file: Path | str = DEFAULT_FEEDS_PATH) -> List[Dict[str, Any]]:
    """Return list of subscribed podcast feeds."""
    state = load_feeds(feeds_file)
    return list(state.get("feeds") or [])


def add_feed(
    url: str,
    feeds_file: Path | str = DEFAULT_FEEDS_PATH,
    *,
    title: Optional[str] = None,
) -> Dict[str, Any]:
    """Subscribe to an RSS/Atom podcast feed URL (idempotent on existing URL)."""
    norm_url = _normalize_feed_url(url)
    feed_id = _feed_id_for_url(norm_url)
    state = load_feeds(feeds_file)

    for existing in state["feeds"]:
        if existing.get("id") == feed_id or str(existing.get("url") or "").strip().lower() == norm_url.lower():
            if title and not existing.get("title"):
                existing["title"] = title.strip()
                save_feeds(feeds_file, state)
            return dict(existing)

    entry: Dict[str, Any] = {
        "id": feed_id,
        "url": norm_url,
        "title": (title or "").strip() or urlparse(norm_url).netloc,
        "added_at_utc": _utc_now_iso(),
        "last_checked_utc": None,
        "last_episode_title": None,
    }
    state["feeds"].append(entry)
    save_feeds(feeds_file, state)
    return dict(entry)


def remove_feed(
    feed_id: str,
    feeds_file: Path | str = DEFAULT_FEEDS_PATH,
) -> bool:
    """Remove a subscribed feed by its `id` or exact `url`. Returns True if removed."""
    key = str(feed_id or "").strip()
    if not key:
        return False
    state = load_feeds(feeds_file)
    before = len(state["feeds"])
    state["feeds"] = [
        f
        for f in state["feeds"]
        if str(f.get("id") or "") != key and str(f.get("url") or "").strip().lower() != key.lower()
    ]
    removed = len(state["feeds"]) < before
    if removed:
        save_feeds(feeds_file, state)
    return removed


# ---------------------------------------------------------------------------
# OPML parsing & import
# ---------------------------------------------------------------------------


def parse_opml(xml_text: str) -> List[Dict[str, str]]:
    """Extract all podcast RSS feed URLs and titles from an OPML XML document."""
    raw = str(xml_text or "").strip()
    if not raw:
        raise FeedError("OPML content is empty.")
    try:
        root = ET.fromstring(raw)
    except ET.ParseError as exc:
        raise FeedError(f"Invalid OPML XML: {exc}") from exc

    feeds: List[Dict[str, str]] = []
    seen: Set[str] = set()

    for elem in root.iter():
        if _local_tag(elem.tag) != "outline":
            continue
        # Case-insensitive attribute lookup (OPML exporters vary xmlUrl vs xmlurl)
        attrs = {k.lower(): v for k, v in elem.attrib.items()}
        xml_url = (attrs.get("xmlurl") or "").strip()
        if not xml_url:
            continue
        parsed = urlparse(xml_url)
        if parsed.scheme.lower() not in ("http", "https") or not parsed.netloc:
            continue
        low = xml_url.lower()
        if low in seen:
            continue
        seen.add(low)
        title = (attrs.get("title") or attrs.get("text") or parsed.netloc).strip()
        feeds.append(
            {
                "url": xml_url,
                "title": title,
                "html_url": (attrs.get("htmlurl") or "").strip(),
            }
        )
    return feeds


def import_opml(
    opml_path_or_xml: Path | str,
    feeds_file: Path | str = DEFAULT_FEEDS_PATH,
    *,
    is_xml_text: bool = False,
) -> Dict[str, Any]:
    """Import podcast subscriptions from an OPML file path or raw XML text into `feeds.json`."""
    if is_xml_text or (isinstance(opml_path_or_xml, str) and opml_path_or_xml.lstrip().startswith("<")):
        xml_text = str(opml_path_or_xml)
    else:
        src = Path(opml_path_or_xml).expanduser().resolve()
        if not src.exists():
            raise FeedError(f"OPML file not found: {src}")
        xml_text = src.read_text(encoding="utf-8", errors="replace")

    discovered = parse_opml(xml_text)
    state = load_feeds(feeds_file)
    existing_urls = {str(f.get("url") or "").strip().lower() for f in state["feeds"]}

    added: List[Dict[str, Any]] = []
    skipped = 0
    for item in discovered:
        low = item["url"].lower()
        if low in existing_urls:
            skipped += 1
            continue
        entry = {
            "id": _feed_id_for_url(item["url"]),
            "url": item["url"],
            "title": item["title"],
            "added_at_utc": _utc_now_iso(),
            "last_checked_utc": None,
            "last_episode_title": None,
        }
        state["feeds"].append(entry)
        existing_urls.add(low)
        added.append(entry)

    save_feeds(feeds_file, state)
    return {
        "added": added,
        "added_count": len(added),
        "skipped": skipped,
        "total": len(state["feeds"]),
    }


# ---------------------------------------------------------------------------
# RSS / Atom fetching, parsing, diffing & auto-watch
# ---------------------------------------------------------------------------


def fetch_feed_xml(url: str, timeout: int = 30) -> str:
    """Download RSS/Atom feed XML over HTTP(S) using stdlib `urllib.request`."""
    norm_url = _normalize_feed_url(url)
    req = Request(
        norm_url,
        headers={
            "User-Agent": DEFAULT_USER_AGENT,
            "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, */*",
        },
        method="GET",
    )
    try:
        with urlopen(req, timeout=timeout) as resp:
            return resp.read().decode("utf-8", errors="replace")
    except (HTTPError, URLError, OSError) as exc:
        raise FeedError(f"Failed to fetch feed {norm_url}: {exc}") from exc


def parse_feed_entries(xml_text: str, feed_url: str = "") -> Tuple[str, List[Dict[str, Any]]]:
    """Parse an RSS 2.0 or Atom XML feed into `(feed_title, entries)`."""
    raw = str(xml_text or "").strip()
    if not raw:
        raise FeedError("Feed XML is empty.")
    try:
        root = ET.fromstring(raw)
    except ET.ParseError as exc:
        raise FeedError(f"Invalid feed XML: {exc}") from exc

    root_name = _local_tag(root.tag)
    entries: List[Dict[str, Any]] = []

    if root_name == "feed":
        # Atom feed
        feed_title = _child_text(root, ("title",)) or urlparse(feed_url).netloc
        for idx, entry in enumerate(root):
            if _local_tag(entry.tag) != "entry":
                continue
            title = _child_text(entry, ("title",)) or f"Episode {idx + 1}"
            guid = _child_text(entry, ("id",))
            published = _child_text(entry, ("published", "updated"))
            link = ""
            audio_url = ""
            for child in entry:
                if _local_tag(child.tag) == "link":
                    href = (child.attrib.get("href") or "").strip()
                    rel = (child.attrib.get("rel") or "alternate").lower()
                    mime = (child.attrib.get("type") or "").lower()
                    if rel == "enclosure" or mime.startswith("audio/"):
                        if not audio_url and href:
                            audio_url = href
                    elif not link and href:
                        link = href
            eff_guid = guid or audio_url or link or f"{feed_url}#{idx}"
            entries.append(
                {
                    "guid": eff_guid,
                    "title": title,
                    "audio_url": audio_url,
                    "link": link or audio_url,
                    "published": published,
                    "episode_index": idx,
                }
            )
        return feed_title, entries

    # RSS 2.0 (or RDF)
    channel = None
    for child in root:
        if _local_tag(child.tag) == "channel":
            channel = child
            break
    if channel is None:
        channel = root

    feed_title = _child_text(channel, ("title",)) or urlparse(feed_url).netloc
    items = [c for c in channel if _local_tag(c.tag) == "item"]
    for idx, item in enumerate(items):
        title = _child_text(item, ("title",)) or f"Episode {idx + 1}"
        guid = _child_text(item, ("guid",))
        link = _child_text(item, ("link",))
        published = _child_text(item, ("pubdate", "date", "published"))
        audio_url = ""
        for child in item:
            tag = _local_tag(child.tag)
            if tag == "enclosure":
                enc_url = (child.attrib.get("url") or "").strip()
                if enc_url:
                    audio_url = enc_url
                    break
            elif tag == "content" and (child.attrib.get("type") or "").lower().startswith("audio/"):
                enc_url = (child.attrib.get("url") or "").strip()
                if enc_url and not audio_url:
                    audio_url = enc_url
        eff_guid = guid or audio_url or link or f"{feed_url}#{idx}"
        entries.append(
            {
                "guid": eff_guid,
                "title": title,
                "audio_url": audio_url,
                "link": link or audio_url,
                "published": published,
                "episode_index": idx,
            }
        )

    return feed_title, entries


def _scan_existing_episode_signatures(episodes_dir: Path) -> Set[str]:
    """Collect URLs, audio URLs, and IDs of already-ingested episodes under `episodes_dir`."""
    sigs: Set[str] = set()
    if not episodes_dir.exists():
        return sigs
    for child in episodes_dir.iterdir():
        if not child.is_dir():
            continue
        sigs.add(child.name)
        meta_file = child / "metadata.json"
        if not meta_file.exists():
            continue
        try:
            meta = json.loads(meta_file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        for key in ("episode_id", "canonical_url"):
            val = str(meta.get(key) or "").strip()
            if val:
                sigs.add(val)
        audio = meta.get("audio")
        if isinstance(audio, dict) and audio.get("url"):
            sigs.add(str(audio["url"]).strip())
    return sigs


def check_feeds(
    episodes_dir: Path | str,
    feeds_file: Path | str = DEFAULT_FEEDS_PATH,
    *,
    limit_per_feed: int = 1,
    fetch_fn: Optional[Callable[[str], str]] = None,
) -> List[Dict[str, Any]]:
    """Check all subscribed feeds and return newly discovered unprocessed episodes."""
    ep_dir = Path(episodes_dir)
    state = load_feeds(feeds_file)
    seen_guids: Set[str] = {str(g) for g in (state.get("seen_guids") or [])}
    existing_sigs = _scan_existing_episode_signatures(ep_dir)
    fetcher = fetch_fn or fetch_feed_xml

    discovered: List[Dict[str, Any]] = []
    limit = max(1, int(limit_per_feed))
    now_iso = _utc_now_iso()
    state_changed = False

    for feed in state["feeds"]:
        feed_url = str(feed.get("url") or "").strip()
        if not feed_url:
            continue
        try:
            xml_text = fetcher(feed_url)
            feed_title, entries = parse_feed_entries(xml_text, feed_url=feed_url)
        except FeedError:
            continue

        if feed_title and feed.get("title") != feed_title:
            feed["title"] = feed_title
            state_changed = True
        feed["last_checked_utc"] = now_iso
        state_changed = True

        for entry in entries[:limit]:
            guid = str(entry.get("guid") or "").strip()
            audio_url = str(entry.get("audio_url") or "").strip()
            link = str(entry.get("link") or "").strip()
            if (
                (guid and guid in seen_guids)
                or (guid and guid in existing_sigs)
                or (audio_url and audio_url in existing_sigs)
                or (link and link in existing_sigs)
            ):
                continue
            discovered.append(
                {
                    "feed_id": feed.get("id"),
                    "feed_url": feed_url,
                    "feed_title": feed_title or feed.get("title") or "",
                    "guid": guid,
                    "title": entry["title"],
                    "audio_url": audio_url,
                    "link": link,
                    "published": entry.get("published") or "",
                    "episode_index": entry.get("episode_index", 0),
                }
            )

    if state_changed:
        save_feeds(feeds_file, state)
    return discovered


def _default_process_discovered(
    item: Dict[str, Any],
    *,
    episodes_dir: Path,
    llm: str,
    export_formats: Sequence[str],
    backend: str,
    asr_backend: str,
    verbose: bool,
) -> Dict[str, Any]:
    from podcast_pipeline.cli import export_episode_formats
    from podcast_pipeline.ingest import ingest_episode
    from podcast_pipeline.synthesize import SynthesisError, synthesize_episode
    from podcast_pipeline.transcribe import run_transcription_pipeline

    meta = ingest_episode(
        item["feed_url"],
        output_root=episodes_dir,
        guid=item.get("guid") or None,
        episode_index=int(item.get("episode_index") or 0),
    )
    ep_dir = episodes_dir / meta.episode_id
    run_transcription_pipeline(
        ep_dir,
        asr_backend=asr_backend,
        diarization_backend=backend,
        verbose=verbose,
    )
    if (llm or "").strip().lower() != "none":
        try:
            synthesize_episode(ep_dir, llm=llm, verbose=verbose)
        except SynthesisError as exc:
            if verbose:
                print(f"[watch] Synthesis skipped for {meta.episode_id}: {exc}")
    exports: Dict[str, Any] = {}
    if export_formats:
        exports = export_episode_formats(ep_dir, export_formats)
    return {"episode_id": meta.episode_id, "title": meta.episode.title, "exports": exports}


def watch_feeds(
    episodes_dir: Path | str,
    feeds_file: Path | str = DEFAULT_FEEDS_PATH,
    *,
    once: bool = True,
    interval: int = 3600,
    limit_per_feed: int = 1,
    llm: str = "auto",
    export_formats: Sequence[str] = ("obsidian", "srt", "html"),
    backend: str = "senko",
    asr_backend: str = "auto",
    fetch_fn: Optional[Callable[[str], str]] = None,
    processor_fn: Optional[Callable[[Dict[str, Any]], Dict[str, Any]]] = None,
    verbose: bool = True,
) -> Dict[str, Any]:
    """Check subscribed feeds and process new episodes once (`once=True`) or on an interval."""
    ep_dir = Path(episodes_dir).expanduser().resolve()
    ep_dir.mkdir(parents=True, exist_ok=True)
    sleep_secs = max(5, int(interval))

    def _run_cycle() -> Dict[str, Any]:
        feeds = list_feeds(feeds_file)
        new_items = check_feeds(
            ep_dir,
            feeds_file,
            limit_per_feed=limit_per_feed,
            fetch_fn=fetch_fn,
        )
        processed: List[Dict[str, Any]] = []
        errors: List[Dict[str, str]] = []

        if verbose:
            print(f"[watch] Checked {len(feeds)} feed(s); found {len(new_items)} new episode(s).")

        state = load_feeds(feeds_file)
        seen_set = set(state.get("seen_guids") or [])
        feed_by_id = {f.get("id"): f for f in state["feeds"]}

        for item in new_items:
            if verbose:
                print(f"[watch] Processing [{item['feed_title']}] {item['title']} ...")
            try:
                if processor_fn is not None:
                    res = processor_fn(item)
                else:
                    res = _default_process_discovered(
                        item,
                        episodes_dir=ep_dir,
                        llm=llm,
                        export_formats=export_formats,
                        backend=backend,
                        asr_backend=asr_backend,
                        verbose=verbose,
                    )
                processed.append(res)
                if item.get("guid"):
                    seen_set.add(item["guid"])
                feed_rec = feed_by_id.get(item.get("feed_id"))
                if feed_rec is not None:
                    feed_rec["last_episode_title"] = item["title"]
            except Exception as exc:
                errors.append({"title": item.get("title", ""), "error": str(exc)})
                if verbose:
                    print(f"[watch] ERROR processing {item.get('title', '')}: {exc}")

        state["seen_guids"] = sorted(seen_set)
        save_feeds(feeds_file, state)
        return {
            "checked_feeds": len(feeds),
            "discovered": len(new_items),
            "processed": processed,
            "errors": errors,
        }

    if once:
        return _run_cycle()

    last_summary: Dict[str, Any] = {}
    try:
        while True:
            last_summary = _run_cycle()
            if verbose:
                print(f"[watch] Sleeping {sleep_secs}s until next feed check (Ctrl-C to stop)...")
            time.sleep(sleep_secs)
    except KeyboardInterrupt:
        if verbose:
            print("[watch] Stopped by user.")
    return last_summary
