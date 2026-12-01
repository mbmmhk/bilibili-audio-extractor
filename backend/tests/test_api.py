import json

import pytest

from fastapi.testclient import TestClient

from songline import api, jobs
from songline.config import Settings
from songline.models import Job, JobOptions, Stage, VideoInfo


def _app(tmp_path, monkeypatch):
    s = Settings(data_dir=tmp_path)
    monkeypatch.setattr(api, "settings", s)
    s.ensure_dirs()
    return s


def test_transcript_is_read_from_the_file_next_to_the_audio(tmp_path, monkeypatch):
    s = _app(tmp_path, monkeypatch)
    video = VideoInfo(bvid="BV1xx411c7mD", aid=1, cover="", page=1, title="t", owner="o", duration=60)
    job = Job(id="j1", url="u", options=JobOptions(), created_at=0, updated_at=0, video=video, stage=Stage.done)
    jobs.JobStore(s.db_path).save(job)
    (s.audio_dir / "BV1xx411c7mD_p1.segments.json").write_text(
        json.dumps([{"start": 1.0, "end": 2.0, "text": "你好"}], ensure_ascii=False)
    )
    with TestClient(api.create_app()) as c:
        assert c.get("/api/jobs/j1/transcript").json()[0]["text"] == "你好"
        assert c.get("/api/jobs/nope/transcript").status_code == 404


@pytest.mark.asyncio
async def test_subscriber_entries_are_dropped_when_streams_end(tmp_path):
    store = jobs.JobStore(tmp_path / "db.sqlite")
    job = Job(id="j1", url="u", options=JobOptions(), created_at=0, updated_at=0, stage=Stage.done)
    store.save(job)
    m = jobs.JobManager(store, cache=None)
    got = [j async for j in m.subscribe("j1")]
    assert [j.id for j in got] == ["j1"]
    assert m._subs == {}


def _done_job(s, timeline):
    video = VideoInfo(bvid="BV1xx411c7mD", aid=1, cover="", page=1, title="t", owner="o", duration=600)
    job = Job(id="j1", url="u", options=JobOptions(), created_at=0, updated_at=0, video=video, stage=Stage.done,
              timeline=timeline)
    jobs.JobStore(s.db_path).save(job)


def _entries():
    from songline.models import SongRef, TimelineEntry

    return [
        TimelineEntry(start=10, end=60, song=SongRef(title="路小雨", artist="A"), confidence=0.5,
                      sources=["lyrics"], alternatives=[SongRef(title="魔术手", artist="B")]),
        TimelineEntry(start=100, end=160, song=SongRef(title="小星星", artist="C"), confidence=0.9, sources=["lyrics"]),
    ]


def test_correcting_an_entry(tmp_path, monkeypatch):
    s = _app(tmp_path, monkeypatch)
    _done_job(s, _entries())
    with TestClient(api.create_app()) as c:
        r = c.patch("/api/jobs/j1/timeline/0", json={"title": "魔术手", "artist": "B"})
        assert r.status_code == 200
        e = r.json()["timeline"][0]
        assert e["song"]["title"] == "魔术手" and e["edited"] and e["confidence"] == 1.0
        assert "manual" in e["sources"] and e["alternatives"] == []
        # 改时间后按开始时间重新排序
        r = c.patch("/api/jobs/j1/timeline/0", json={"start": 200, "end": 260})
        assert [x["song"]["title"] for x in r.json()["timeline"]] == ["小星星", "魔术手"]
        assert c.patch("/api/jobs/j1/timeline/0", json={"start": 50, "end": 40}).status_code == 400
        assert c.patch("/api/jobs/j1/timeline/9", json={"title": "x"}).status_code == 404
        # 保存下来了
        assert c.get("/api/jobs/j1").json()["timeline"][1]["song"]["title"] == "魔术手"


def test_removing_an_entry_and_running_jobs_are_read_only(tmp_path, monkeypatch):
    s = _app(tmp_path, monkeypatch)
    _done_job(s, _entries())
    with TestClient(api.create_app()) as c:
        r = c.delete("/api/jobs/j1/timeline/0")
        assert [x["song"]["title"] for x in r.json()["timeline"]] == ["小星星"]
    job = jobs.JobStore(s.db_path).get("j1")
    job.stage = Stage.transcribing
    jobs.JobStore(s.db_path).save(job)

    async def no_resume(self):  # 别让后台把这条「识别中」的任务真的跑起来
        pass

    monkeypatch.setattr(jobs.JobManager, "start", no_resume)
    with TestClient(api.create_app()) as c:
        assert c.delete("/api/jobs/j1/timeline/0").status_code == 409


def test_transcript_drops_whisper_hallucinations(tmp_path, monkeypatch):
    s = _app(tmp_path, monkeypatch)
    _done_job(s, [])
    (s.audio_dir / "BV1xx411c7mD_p1.segments.json").write_text(
        json.dumps([{"start": 0, "end": 1, "text": "Zither Harp"}, {"start": 2, "end": 3, "text": "你好"}], ensure_ascii=False)
    )
    with TestClient(api.create_app()) as c:
        assert [x["text"] for x in c.get("/api/jobs/j1/transcript").json()] == ["你好"]
