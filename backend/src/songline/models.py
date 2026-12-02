"""Shared data models (also the API's wire format)."""

from __future__ import annotations

from enum import Enum
from typing import Literal

from pydantic import BaseModel, Field


class VideoPage(BaseModel):
    page: int
    cid: int
    title: str
    duration: int


class VideoInfo(BaseModel):
    bvid: str
    aid: int
    title: str
    owner: str
    cover: str
    duration: int
    page: int = 1
    pages: list[VideoPage] = Field(default_factory=list)
    description: str = ""

    @property
    def url(self) -> str:
        return f"https://www.bilibili.com/video/{self.bvid}" + (f"?p={self.page}" if self.page > 1 else "")


class Segment(BaseModel):
    """One Whisper transcript segment."""

    start: float
    end: float
    text: str


class SongRef(BaseModel):
    title: str
    artist: str
    netease_id: int | None = None


Source = Literal["lyrics", "shazam", "spoken", "manual"]


class TimelineEntry(BaseModel):
    start: float
    end: float
    song: SongRef | None  # None = singing detected but not identified
    confidence: float  # 0..1
    sources: list[Source] = Field(default_factory=list)
    evidence: str = ""  # a transcript line that matched
    alternatives: list[SongRef] = Field(default_factory=list)
    edited: bool = False  # the user corrected this entry by hand
    # How close the singer's voice is to the stream's main voice (see voice.py). None = not checked.
    voice: float | None = None


class Stage(str, Enum):
    queued = "queued"
    resolving = "resolving"
    downloading = "downloading"
    transcribing = "transcribing"
    matching = "matching"
    verifying = "verifying"
    done = "done"
    failed = "failed"
    cancelled = "cancelled"


class JobOptions(BaseModel):
    shazam: bool = True


class Job(BaseModel):
    id: str
    url: str
    options: JobOptions = Field(default_factory=JobOptions)
    stage: Stage = Stage.queued
    progress: float = 0.0  # 0..1 within the whole job
    message: str = ""
    # Transcribing at background priority because the user is at the computer (see priority.py): slower, on purpose.
    slowed: bool = False
    error: str | None = None
    video: VideoInfo | None = None
    timeline: list[TimelineEntry] = Field(default_factory=list)
    created_at: float
    updated_at: float

    @property
    def finished(self) -> bool:
        return self.stage in (Stage.done, Stage.failed, Stage.cancelled)


# --- Browsing an uploader's collections (合集) and series (系列) ---------------------------------------------------

class BiliOwner(BaseModel):
    """A Bilibili uploader (UP 主)."""

    mid: int
    name: str
    face: str = ""


SourceKind = Literal["season", "series"]


class BiliSource(BaseModel):
    """A collection (合集, "season") or series (系列) of an uploader's videos."""

    kind: SourceKind
    id: int
    title: str
    total: int
    cover: str = ""
    # Any video in a collection: its details carry the whole collection (the collection's own list API is
    # behind Bilibili's risk control). Unused for series.
    sample_bvid: str | None = None


class RemoteVideo(BaseModel):
    """A video on Bilibili, not (necessarily) recognized yet."""

    bvid: str
    title: str
    pubdate: int  # unix seconds
    duration: int  # seconds
    cover: str = ""


class LinkLookup(BaseModel):
    """What a pasted link points at, for offering to browse the rest."""

    owner: BiliOwner | None = None
    video: RemoteVideo | None = None
    # The collection the video is in, or the collection / series the link itself names.
    source: BiliSource | None = None
    # All of the owner's collections and series.
    sources: list[BiliSource] = Field(default_factory=list)


class SourcePage(BaseModel):
    videos: list[RemoteVideo]
    page: int
    total: int
    has_more: bool
