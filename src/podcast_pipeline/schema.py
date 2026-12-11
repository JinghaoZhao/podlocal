"""Canonical data schemas for the local Podwise-style podcast pipeline.

Zero third-party dependencies (stdlib dataclasses only) so every pipeline stage
(ingestion, local ASR/diarization, Agent translation/structuring, and Notion sync)
shares one stable, serializable contract.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
import json
from pathlib import Path
from typing import Any, Dict, List, Optional


def utc_now_iso() -> str:
    """Return current UTC timestamp in ISO-8601 format."""
    return datetime.now(timezone.utc).isoformat()


def format_timestamp(seconds: float) -> str:
    """Format seconds as MM:SS (< 1 hour) or HH:MM:SS (>= 1 hour)."""
    total = max(0, int(round(seconds)))
    hours, rem = divmod(total, 3600)
    minutes, secs = divmod(rem, 60)
    if hours > 0:
        return f"{hours:02d}:{minutes:02d}:{secs:02d}"
    return f"{minutes:02d}:{secs:02d}"


def parse_timestamp(ts: str) -> int:
    """Parse 'MM:SS', 'HH:MM:SS', or integer seconds string into seconds."""
    text = ts.strip()
    if not text:
        return 0
    if ":" not in text:
        try:
            return max(0, int(float(text)))
        except ValueError:
            return 0
    parts = [p.strip() for p in text.split(":")]
    try:
        nums = [int(float(p)) for p in parts]
    except ValueError:
        return 0
    if len(nums) == 2:
        return nums[0] * 60 + nums[1]
    if len(nums) == 3:
        return nums[0] * 3600 + nums[1] * 60 + nums[2]
    return 0


# ---------------------------------------------------------------------------
# Stage 1: Ingestion Metadata Schema (metadata.json v1.0)
# ---------------------------------------------------------------------------


@dataclass
class PodcastInfo:
    title: str = ""
    author: Optional[str] = None
    brief: Optional[str] = None
    description: Optional[str] = None
    sync_mode: Optional[str] = None
    episode_count: Optional[int] = None
    subscription_count: Optional[int] = None
    cover_url: Optional[str] = None
    feed_url: Optional[str] = None
    podcasters: List[Dict[str, Any]] = field(default_factory=list)

    @classmethod
    def from_dict(cls, data: Optional[Dict[str, Any]]) -> "PodcastInfo":
        d = data or {}
        return cls(
            title=str(d.get("title") or ""),
            author=d.get("author"),
            brief=d.get("brief"),
            description=d.get("description"),
            sync_mode=d.get("sync_mode"),
            episode_count=d.get("episode_count"),
            subscription_count=d.get("subscription_count"),
            cover_url=d.get("cover_url"),
            feed_url=d.get("feed_url"),
            podcasters=list(d.get("podcasters") or []),
        )


@dataclass
class EpisodeInfo:
    title: str = ""
    pub_date_utc: Optional[str] = None
    pub_date_cst: Optional[str] = None
    duration_seconds: int = 0
    duration_formatted: str = "00:00"
    status: Optional[str] = None
    pay_type: Optional[str] = None
    is_private_media: bool = False
    is_transcript_enabled: bool = False
    transcript_url: Optional[str] = None
    transcript_type: Optional[str] = None
    cover_url: Optional[str] = None
    cover_dimensions: Optional[Dict[str, Any]] = None
    labels: List[str] = field(default_factory=list)
    stats: Dict[str, Any] = field(default_factory=dict)

    @classmethod
    def from_dict(cls, data: Optional[Dict[str, Any]]) -> "EpisodeInfo":
        d = data or {}
        dur = int(d.get("duration_seconds") or 0)
        return cls(
            title=str(d.get("title") or ""),
            pub_date_utc=d.get("pub_date_utc"),
            pub_date_cst=d.get("pub_date_cst"),
            duration_seconds=dur,
            duration_formatted=str(d.get("duration_formatted") or format_timestamp(dur)),
            status=d.get("status"),
            pay_type=d.get("pay_type"),
            is_private_media=bool(d.get("is_private_media", False)),
            is_transcript_enabled=bool(d.get("is_transcript_enabled", False)),
            transcript_url=d.get("transcript_url"),
            transcript_type=d.get("transcript_type"),
            cover_url=d.get("cover_url"),
            cover_dimensions=d.get("cover_dimensions"),
            labels=list(d.get("labels") or []),
            stats=dict(d.get("stats") or {}),
        )


@dataclass
class LanguageInfo:
    primary: str = "unknown"
    is_bilingual: bool = False
    has_code_switching: bool = False
    notes: str = ""

    @classmethod
    def from_dict(cls, data: Optional[Dict[str, Any]]) -> "LanguageInfo":
        d = data or {}
        return cls(
            primary=str(d.get("primary") or "unknown"),
            is_bilingual=bool(d.get("is_bilingual", False)),
            has_code_switching=bool(d.get("has_code_switching", False)),
            notes=str(d.get("notes") or ""),
        )


@dataclass
class SpeakerInfo:
    role: str = "speaker"  # "host" | "guest" | "speaker"
    name: str = ""
    title: Optional[str] = None
    platform_handle: Optional[str] = None

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "SpeakerInfo":
        return cls(
            role=str(data.get("role") or "speaker"),
            name=str(data.get("name") or ""),
            title=data.get("title"),
            platform_handle=data.get("platform_handle"),
        )


@dataclass
class ShownoteChapter:
    start_seconds: int
    timestamp: str
    title: str

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "ShownoteChapter":
        start = int(data.get("start_seconds") or 0)
        return cls(
            start_seconds=start,
            timestamp=str(data.get("timestamp") or format_timestamp(start)),
            title=str(data.get("title") or ""),
        )


@dataclass
class AudioInfo:
    url: Optional[str] = None
    mime_type: Optional[str] = None
    expected_size_bytes: Optional[int] = None
    local_path: Optional[str] = None
    local_size_bytes: Optional[int] = None
    format: Optional[str] = None
    channels: Optional[int] = None
    sample_rate_hz: Optional[int] = None
    bitrate_bps: Optional[int] = None
    measured_duration_seconds: Optional[float] = None

    @classmethod
    def from_dict(cls, data: Optional[Dict[str, Any]]) -> "AudioInfo":
        d = data or {}
        return cls(
            url=d.get("url"),
            mime_type=d.get("mime_type"),
            expected_size_bytes=d.get("expected_size_bytes"),
            local_path=d.get("local_path"),
            local_size_bytes=d.get("local_size_bytes"),
            format=d.get("format"),
            channels=d.get("channels"),
            sample_rate_hz=d.get("sample_rate_hz"),
            bitrate_bps=d.get("bitrate_bps"),
            measured_duration_seconds=d.get("measured_duration_seconds"),
        )


@dataclass
class EpisodeMetadata:
    source_platform: str
    episode_id: str
    canonical_url: str
    podcast: PodcastInfo = field(default_factory=PodcastInfo)
    episode: EpisodeInfo = field(default_factory=EpisodeInfo)
    language: LanguageInfo = field(default_factory=LanguageInfo)
    speakers_from_shownotes: List[SpeakerInfo] = field(default_factory=list)
    chapters_from_shownotes: List[ShownoteChapter] = field(default_factory=list)
    audio: AudioInfo = field(default_factory=AudioInfo)
    podcast_id: Optional[str] = None
    podcast_url: Optional[str] = None
    fetched_at_utc: str = field(default_factory=utc_now_iso)
    schema_version: str = "1.0"

    @property
    def title(self) -> str:
        return self.episode.title

    @property
    def show_title(self) -> str:
        return self.podcast.title

    @property
    def speaker_names(self) -> List[str]:
        return [s.name for s in self.speakers_from_shownotes if s.name]

    def to_dict(self) -> Dict[str, Any]:
        return {
            "schema_version": self.schema_version,
            "source_platform": self.source_platform,
            "episode_id": self.episode_id,
            "podcast_id": self.podcast_id,
            "canonical_url": self.canonical_url,
            "podcast_url": self.podcast_url,
            "podcast": asdict(self.podcast),
            "episode": asdict(self.episode),
            "language": asdict(self.language),
            "speakers_from_shownotes": [asdict(s) for s in self.speakers_from_shownotes],
            "chapters_from_shownotes": [asdict(c) for c in self.chapters_from_shownotes],
            "audio": asdict(self.audio),
            "fetched_at_utc": self.fetched_at_utc,
        }

    def save_json(self, path: Path | str) -> Path:
        out_path = Path(path)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(
            json.dumps(self.to_dict(), ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        return out_path

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "EpisodeMetadata":
        return cls(
            schema_version=str(data.get("schema_version") or "1.0"),
            source_platform=str(data.get("source_platform") or "unknown"),
            episode_id=str(data.get("episode_id") or ""),
            podcast_id=data.get("podcast_id"),
            canonical_url=str(data.get("canonical_url") or ""),
            podcast_url=data.get("podcast_url"),
            podcast=PodcastInfo.from_dict(data.get("podcast")),
            episode=EpisodeInfo.from_dict(data.get("episode")),
            language=LanguageInfo.from_dict(data.get("language")),
            speakers_from_shownotes=[
                SpeakerInfo.from_dict(s) for s in (data.get("speakers_from_shownotes") or [])
            ],
            chapters_from_shownotes=[
                ShownoteChapter.from_dict(c) for c in (data.get("chapters_from_shownotes") or [])
            ],
            audio=AudioInfo.from_dict(data.get("audio")),
            fetched_at_utc=str(data.get("fetched_at_utc") or utc_now_iso()),
        )

    @classmethod
    def load_json(cls, path: Path | str) -> "EpisodeMetadata":
        return cls.from_dict(json.loads(Path(path).read_text(encoding="utf-8")))


# ---------------------------------------------------------------------------
# Stage 2/3: Transcript & Podwise Structured Output Schema
# ---------------------------------------------------------------------------


@dataclass
class TranscriptTurn:
    """A single speaker-attributed utterance or paragraph turn.

    Aligns with both local ASR output (`transcript_raw.json`) and Podwise's
    canonical `transcripts[]` + bilingual translation model.
    """

    index: int
    start: float
    end: float
    speaker: str
    text: str
    time: str = ""
    language: Optional[str] = None
    translation: Optional[str] = None
    translation_language: Optional[str] = None
    chapter_index: Optional[int] = None

    def __post_init__(self) -> None:
        if not self.time:
            self.time = format_timestamp(self.start)

    @property
    def content(self) -> str:
        """Podwise API alias for `text`."""
        return self.text

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        return d

    @classmethod
    def from_dict(cls, data: Dict[str, Any], default_index: int = 0) -> "TranscriptTurn":
        start = float(data.get("start") or 0.0)
        end = float(data.get("end") if data.get("end") is not None else start)
        text = data.get("text")
        if text is None:
            text = data.get("content") or ""
        return cls(
            index=int(data.get("index", default_index)),
            start=start,
            end=end,
            time=str(data.get("time") or format_timestamp(start)),
            speaker=str(data.get("speaker") or "Speaker 1"),
            text=str(text),
            language=data.get("language"),
            translation=data.get("translation"),
            translation_language=data.get("translation_language"),
            chapter_index=data.get("chapter_index"),
        )


@dataclass
class Chapter:
    """Podwise AI-generated chapter / outline entry."""

    time: str
    title: str
    summary: str
    start_seconds: Optional[float] = None
    end_seconds: Optional[float] = None
    has_ads: bool = False
    title_translated: Optional[str] = None
    summary_translated: Optional[str] = None

    def __post_init__(self) -> None:
        if self.start_seconds is None and self.time:
            self.start_seconds = float(parse_timestamp(self.time))

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "Chapter":
        return cls(
            time=str(data.get("time") or "00:00"),
            title=str(data.get("title") or ""),
            summary=str(data.get("summary") or ""),
            start_seconds=data.get("start_seconds"),
            end_seconds=data.get("end_seconds"),
            has_ads=bool(data.get("has_ads", False)),
            title_translated=data.get("title_translated"),
            summary_translated=data.get("summary_translated"),
        )


@dataclass
class QAItem:
    """Podwise Key Q&A item with speaker attribution."""

    question: str
    answer: str
    question_speaker: str = ""
    answer_speaker: str = ""
    question_translated: Optional[str] = None
    answer_translated: Optional[str] = None
    timestamp: Optional[str] = None

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "QAItem":
        return cls(
            question=str(data.get("question") or ""),
            answer=str(data.get("answer") or ""),
            question_speaker=str(data.get("question_speaker") or ""),
            answer_speaker=str(data.get("answer_speaker") or ""),
            question_translated=data.get("question_translated"),
            answer_translated=data.get("answer_translated"),
            timestamp=data.get("timestamp"),
        )


@dataclass
class KeywordItem:
    """Podwise Keyword / Entity / Glossary entry."""

    key: str
    desc: str
    translation: Optional[str] = None
    desc_translated: Optional[str] = None
    category: Optional[str] = None

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "KeywordItem":
        return cls(
            key=str(data.get("key") or ""),
            desc=str(data.get("desc") or ""),
            translation=data.get("translation"),
            desc_translated=data.get("desc_translated"),
            category=data.get("category"),
        )


@dataclass
class HighlightItem:
    """Podwise verbatim Highlight / Quote with timestamp."""

    time: str
    content: str
    speaker: Optional[str] = None
    start_seconds: Optional[float] = None
    translation: Optional[str] = None

    def __post_init__(self) -> None:
        if self.start_seconds is None and self.time:
            self.start_seconds = float(parse_timestamp(self.time))

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "HighlightItem":
        return cls(
            time=str(data.get("time") or "00:00"),
            content=str(data.get("content") or ""),
            speaker=data.get("speaker"),
            start_seconds=data.get("start_seconds"),
            translation=data.get("translation"),
        )


@dataclass
class PodwiseNotes:
    """Complete canonical Podwise-style structured output bundle for Notion & Markdown export."""

    episode_id: str
    canonical_url: str
    title: str
    podcast_title: str
    source_platform: str
    published_date: Optional[str] = None
    duration_seconds: int = 0
    duration_formatted: str = "00:00"
    primary_language: str = "zh-CN"
    translation_language: Optional[str] = "en"
    bilingual: bool = True
    speakers: List[str] = field(default_factory=list)
    cover_url: Optional[str] = None
    one_line_summary: str = ""
    summary: str = ""
    summary_translated: Optional[str] = None
    takeaways: List[str] = field(default_factory=list)
    takeaways_translated: List[str] = field(default_factory=list)
    chapters: List[Chapter] = field(default_factory=list)
    qas: List[QAItem] = field(default_factory=list)
    highlights: List[HighlightItem] = field(default_factory=list)
    keywords: List[KeywordItem] = field(default_factory=list)
    mindmap_markdown: str = ""
    mindmap_parts: List[Dict[str, Any]] = field(default_factory=list)
    mindmap_parts_translated: List[Dict[str, Any]] = field(default_factory=list)
    mindmap_mermaid: Optional[str] = None
    shownotes: str = ""
    transcript: List[TranscriptTurn] = field(default_factory=list)
    generated_at_utc: str = field(default_factory=utc_now_iso)
    schema_version: str = "1.0"

    def to_dict(self) -> Dict[str, Any]:
        return {
            "schema_version": self.schema_version,
            "episode_id": self.episode_id,
            "canonical_url": self.canonical_url,
            "title": self.title,
            "podcast_title": self.podcast_title,
            "source_platform": self.source_platform,
            "published_date": self.published_date,
            "duration_seconds": self.duration_seconds,
            "duration_formatted": self.duration_formatted or format_timestamp(self.duration_seconds),
            "primary_language": self.primary_language,
            "translation_language": self.translation_language,
            "bilingual": self.bilingual,
            "speakers": list(self.speakers),
            "cover_url": self.cover_url,
            "one_line_summary": self.one_line_summary,
            "summary": self.summary,
            "summary_translated": self.summary_translated,
            "takeaways": list(self.takeaways),
            "takeaways_translated": list(self.takeaways_translated),
            "chapters": [asdict(c) for c in self.chapters],
            "qas": [asdict(q) for q in self.qas],
            "highlights": [asdict(h) for h in self.highlights],
            "keywords": [asdict(k) for k in self.keywords],
            "mindmap_markdown": self.mindmap_markdown,
            "mindmap_parts": list(self.mindmap_parts),
            "mindmap_parts_translated": list(self.mindmap_parts_translated),
            "mindmap_mermaid": self.mindmap_mermaid,
            "shownotes": self.shownotes,
            "transcript": [t.to_dict() for t in self.transcript],
            "generated_at_utc": self.generated_at_utc,
        }

    def save_json(self, path: Path | str) -> Path:
        out_path = Path(path)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(
            json.dumps(self.to_dict(), ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        return out_path

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "PodwiseNotes":
        dur = int(data.get("duration_seconds") or 0)
        return cls(
            schema_version=str(data.get("schema_version") or "1.0"),
            episode_id=str(data.get("episode_id") or ""),
            canonical_url=str(data.get("canonical_url") or ""),
            title=str(data.get("title") or ""),
            podcast_title=str(data.get("podcast_title") or ""),
            source_platform=str(data.get("source_platform") or "unknown"),
            published_date=data.get("published_date"),
            duration_seconds=dur,
            duration_formatted=str(data.get("duration_formatted") or format_timestamp(dur)),
            primary_language=str(data.get("primary_language") or "zh-CN"),
            translation_language=data.get("translation_language"),
            bilingual=bool(data.get("bilingual", data.get("is_bilingual", True))),
            speakers=list(data.get("speakers") or []),
            cover_url=data.get("cover_url"),
            one_line_summary=str(data.get("one_line_summary") or ""),
            summary=str(data.get("summary") or ""),
            summary_translated=data.get("summary_translated"),
            takeaways=list(data.get("takeaways") or []),
            takeaways_translated=list(data.get("takeaways_translated") or []),
            chapters=[Chapter.from_dict(c) for c in (data.get("chapters") or [])],
            qas=[QAItem.from_dict(q) for q in (data.get("qas") or [])],
            highlights=[HighlightItem.from_dict(h) for h in (data.get("highlights") or [])],
            keywords=[KeywordItem.from_dict(k) for k in (data.get("keywords") or [])],
            mindmap_markdown=str(data.get("mindmap_markdown") or ""),
            mindmap_parts=list(data.get("mindmap_parts") or []),
            mindmap_parts_translated=list(data.get("mindmap_parts_translated") or []),
            mindmap_mermaid=data.get("mindmap_mermaid"),
            shownotes=str(data.get("shownotes") or ""),
            transcript=[
                TranscriptTurn.from_dict(t, default_index=i)
                for i, t in enumerate(data.get("transcript") or [])
            ],
            generated_at_utc=str(data.get("generated_at_utc") or utc_now_iso()),
        )

    @classmethod
    def load_json(cls, path: Path | str) -> "PodwiseNotes":
        return cls.from_dict(json.loads(Path(path).read_text(encoding="utf-8")))
