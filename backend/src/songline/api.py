"""HTTP API used by the Mac app (and anything else that wants to drive recognition)."""

from __future__ import annotations

import json
import time
from contextlib import asynccontextmanager
from typing import Literal

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel

from . import bili, browse, priority
from .cache import KVCache
from .config import settings
from .jobs import JobManager, JobStore
from .models import BiliSource, Job, JobOptions, LinkLookup, Segment, SongRef, SourcePage
from .text import is_hallucination


class CreateJob(BaseModel):
    url: str
    options: JobOptions = JobOptions()


class EntryEdit(BaseModel):
    """A hand correction of one timeline entry. Fields left out stay as they are."""

    title: str | None = None
    artist: str | None = None
    start: float | None = None
    end: float | None = None


class Priority(BaseModel):
    """识别时让不让路：auto = 用户在用电脑时降到后台优先级、离开后全速；always = 一直在后台；off = 一直全速。"""

    mode: Literal["auto", "always", "off"]
    # 现在是不是在后台优先级（还没开始检查时为 None）。
    background: bool | None = None


def create_app() -> FastAPI:
    settings.ensure_dirs()
    store = JobStore(settings.db_path)
    manager = JobManager(store, KVCache(settings.data_dir / "cache.db"))

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        await manager.start()
        if settings.voice_check:
            manager.backfill_voice(settings.audio_dir)
        yield
        await manager.stop()

    app = FastAPI(title="Songline", lifespan=lifespan)

    def _get(job_id: str) -> Job:
        job = store.get(job_id)
        if not job:
            raise HTTPException(404, "任务不存在")
        return job

    @app.post("/api/jobs", response_model=Job)
    async def create(body: CreateJob) -> Job:
        if not body.url.strip():
            raise HTTPException(400, "请输入链接")
        return await manager.submit(body.url.strip(), body.options)

    @app.get("/api/jobs", response_model=list[Job])
    async def list_jobs() -> list[Job]:
        return store.list()

    @app.get("/api/jobs/{job_id}", response_model=Job)
    async def get(job_id: str) -> Job:
        return _get(job_id)

    @app.get("/api/jobs/{job_id}/events")
    async def events(job_id: str):
        _get(job_id)

        async def stream():
            async for job in manager.subscribe(job_id):
                yield f"data: {job.model_dump_json()}\n\n"

        return StreamingResponse(stream(), media_type="text/event-stream", headers={"Cache-Control": "no-cache"})

    @app.post("/api/jobs/{job_id}/cancel", response_model=Job)
    async def cancel(job_id: str) -> Job:
        _get(job_id)
        return manager.cancel(job_id)

    @app.delete("/api/jobs/{job_id}", status_code=204)
    async def delete(job_id: str) -> None:
        job = _get(job_id)
        if not job.finished:
            manager.cancel(job_id)
        store.delete(job_id)

    def _editable(job_id: str, index: int) -> Job:
        job = _get(job_id)
        if not job.finished:
            raise HTTPException(409, "识别还没完成，完成后再修改")
        if not 0 <= index < len(job.timeline):
            raise HTTPException(404, "这首歌不存在，可能歌单已经更新了")
        return job

    @app.patch("/api/jobs/{job_id}/timeline/{index}", response_model=Job)
    async def edit_entry(job_id: str, index: int, body: EntryEdit) -> Job:
        job = _editable(job_id, index)
        entry = job.timeline[index]
        if body.title is not None:
            title = body.title.strip()
            if not title:
                raise HTTPException(400, "歌名不能为空")
            artist = (body.artist if body.artist is not None else (entry.song.artist if entry.song else "")).strip()
            entry.song = SongRef(title=title, artist=artist)
            entry.alternatives = [a for a in entry.alternatives if a.title != title]
        start = entry.start if body.start is None else body.start
        end = entry.end if body.end is None else body.end
        limit = float(job.video.duration) if job.video else float("inf")
        if not 0 <= start < end <= limit:
            raise HTTPException(400, "开始时间要早于结束时间，并且在视频时长以内")
        entry.start, entry.end = start, end
        entry.edited = True
        entry.confidence = 1.0
        if "manual" not in entry.sources:
            entry.sources.append("manual")
        job.timeline.sort(key=lambda e: e.start)
        job.updated_at = time.time()
        manager.save_and_publish(job)
        return job

    @app.delete("/api/jobs/{job_id}/timeline/{index}", response_model=Job)
    async def delete_entry(job_id: str, index: int) -> Job:
        job = _editable(job_id, index)
        del job.timeline[index]
        job.updated_at = time.time()
        manager.save_and_publish(job)
        return job

    @app.get("/api/jobs/{job_id}/transcript", response_model=list[Segment])
    async def transcript(job_id: str) -> list[Segment]:
        job = _get(job_id)
        path = bili.transcript_path(job.video, settings.audio_dir) if job.video else None
        if path and path.exists():
            segments = [Segment(**s) for s in json.loads(path.read_text())]
        else:
            segments = store.transcript(job_id) or []
        # Whisper 在纯音乐、静音上会凭空写出字幕署名之类的句子，不当歌词显示。
        return [s for s in segments if not is_hallucination(s.text)]

    @app.get("/api/jobs/{job_id}/audio")
    async def audio(job_id: str):
        job = _get(job_id)
        if not job.video:
            raise HTTPException(404, "音频尚未下载")
        stem = bili.audio_stem(job.video)
        files = [p for p in settings.audio_dir.glob(f"{stem}.*") if p.suffix in (".m4a", ".mp4", ".webm", ".mp3", ".aac", ".flac", ".opus")]
        if not files:
            raise HTTPException(404, "音频尚未下载")
        return FileResponse(files[0], media_type="audio/mp4" if files[0].suffix in (".m4a", ".mp4") else None)

    @app.get("/api/priority", response_model=Priority)
    async def get_priority() -> Priority:
        return Priority(mode=priority.controller.mode, background=priority.controller.background)

    @app.put("/api/priority", response_model=Priority)
    async def set_priority(body: Priority) -> Priority:
        """App 的设置里改了「识别时」就调用，马上生效（正在识别的也一样）。"""
        priority.controller.set_mode(body.mode)
        return await get_priority()

    # --- 浏览 UP 主的合集 / 系列，挑回放批量识别 ---

    @app.get("/api/bili/lookup", response_model=LinkLookup)
    async def bili_lookup(url: str) -> LinkLookup:
        """一个链接（视频、UP 主主页、合集、系列）属于谁、在哪个合集里，以及 UP 主有哪些合集和系列。"""
        try:
            return await browse.lookup(url)
        except bili.BiliError as e:
            raise HTTPException(400, str(e)) from e

    @app.post("/api/bili/videos", response_model=SourcePage)
    async def bili_videos(mid: int, source: BiliSource, page: int = 1) -> SourcePage:
        """合集或系列里的一页视频，新的在前。"""
        try:
            return await browse.videos(mid, source, page)
        except bili.BiliError as e:
            raise HTTPException(400, str(e)) from e

    return app
