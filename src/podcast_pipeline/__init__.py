"""Local-first Podwise-style podcast transcription, translation, and Notion sync pipeline."""

from __future__ import annotations

from typing import Any

from podcast_pipeline.schema import (
    AudioInfo,
    Chapter,
    EpisodeInfo,
    EpisodeMetadata,
    HighlightItem,
    KeywordItem,
    LanguageInfo,
    PodcastInfo,
    PodwiseNotes,
    QAItem,
    ShownoteChapter,
    SpeakerInfo,
    TranscriptTurn,
    format_timestamp,
    parse_timestamp,
)

_INGEST_EXPORTS = {
    "DEFAULT_OUTPUT_ROOT",
    "IngestionError",
    "canonicalize_url",
    "detect_platform",
    "extract_url_from_text",
    "ingest_episode",
}


def __getattr__(name: str) -> Any:
    """Lazy-load ingest exports so `python -m podcast_pipeline.ingest` emits no runpy warning."""
    if name in _INGEST_EXPORTS:
        from podcast_pipeline import ingest as _ingest

        return getattr(_ingest, name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


__all__ = [
    "AudioInfo",
    "Chapter",
    "DEFAULT_OUTPUT_ROOT",
    "EpisodeInfo",
    "EpisodeMetadata",
    "HighlightItem",
    "IngestionError",
    "KeywordItem",
    "LanguageInfo",
    "PodcastInfo",
    "PodwiseNotes",
    "QAItem",
    "ShownoteChapter",
    "SpeakerInfo",
    "TranscriptTurn",
    "canonicalize_url",
    "detect_platform",
    "extract_url_from_text",
    "format_timestamp",
    "ingest_episode",
    "parse_timestamp",
]
