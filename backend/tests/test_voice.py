import numpy as np
import pytest

from songline import jobs, voice
from songline.audio import SAMPLE_RATE
from songline.models import Job, JobOptions, SongRef, Stage, TimelineEntry, VideoInfo

HER, PLAYED = 0.1, 0.3  # fake "voices": the level the audio is filled with


def _stream(entries: list[tuple[float, float, float]]) -> np.ndarray:
    pcm = np.zeros(int(max(e for _, e, _ in entries) + 10) * SAMPLE_RATE, np.float32)
    for start, end, level in entries:
        pcm[int(start * SAMPLE_RATE) : int(end * SAMPLE_RATE)] = level
    return pcm


def _fake_embed(wav: np.ndarray) -> np.ndarray:
    """Her voice and the played recording point different ways (with a little noise)."""
    rng = np.random.default_rng(int(wav.mean() * 1000))
    base = np.array([1.0, 0, 0]) if abs(wav.mean() - HER) < 0.05 else np.array([0, 1.0, 0])
    return base + rng.normal(0, 0.05, 3)


def _entries(spans):
    return [TimelineEntry(start=s, end=e, song=SongRef(title=f"歌{i}", artist=""), confidence=1)
            for i, (s, e, _) in enumerate(spans)]


SPANS = [(0, 200, HER), (210, 400, HER), (410, 430, PLAYED), (440, 640, HER), (650, 840, HER), (850, 1000, PLAYED)]


def test_played_recordings_score_far_below_the_streamer():
    s = voice.scores(_stream(SPANS), _entries(SPANS), _fake_embed)
    hers = [v for v, (_, _, level) in zip(s, SPANS) if level == HER]
    played = [v for v, (_, _, level) in zip(s, SPANS) if level == PLAYED]
    assert min(hers) > 0.9
    assert max(played) < voice.SUSPECT_BELOW


def test_too_few_entries_are_left_unchecked():
    spans = SPANS[:3]
    assert voice.scores(_stream(spans), _entries(spans), _fake_embed) == [None, None, None]


def test_a_failing_check_leaves_the_timeline_alone():
    def broken(_):
        raise RuntimeError("no model")

    timeline = _entries(SPANS)
    assert voice.check(_stream(SPANS), timeline, broken) is False
    assert all(e.voice is None for e in timeline)


def test_short_snippets_get_one_window_and_songs_get_six():
    assert len(voice.clips(10, 25)) == 1
    windows = voice.clips(0, 300)
    assert len(windows) == 6 and all(0 <= a and a + n <= 300 for a, n in windows)


def test_fbank_is_mean_normalised_and_puts_a_tone_in_the_right_band():
    t = np.arange(SAMPLE_RATE * 2) / SAMPLE_RATE
    low = voice.fbank((0.5 * np.sin(2 * np.pi * 300 * t)).astype(np.float32))
    high = voice.fbank((0.5 * np.sin(2 * np.pi * 4000 * t)).astype(np.float32))
    assert low.shape == (198, 80)
    assert np.allclose(low.mean(0), 0, atol=1e-3)
    # the raw log-energy peak sits in a low mel band for 300 Hz and a high one for 4 kHz
    assert np.argmax(_energy(0.5 * np.sin(2 * np.pi * 300 * t))) < 20
    assert np.argmax(_energy(0.5 * np.sin(2 * np.pi * 4000 * t))) > 50
    assert high.shape == low.shape


def _energy(wav):
    frames = (wav[:400] * 32768.0) * voice._WINDOW
    return np.abs(np.fft.rfft(frames, 512)) ** 2 @ voice._BANKS.T


@pytest.mark.asyncio
async def test_backfill_checks_old_jobs_without_undoing_corrections(tmp_path, monkeypatch):
    audio_dir = tmp_path / "audio"
    audio_dir.mkdir()
    video = VideoInfo(bvid="BV1xx411c7mD", aid=1, cover="", page=1, title="t", owner="o", duration=1000)
    (audio_dir / "BV1xx411c7mD_p1.m4a").write_bytes(b"")
    (audio_dir / "BV1xx411c7mD_p1.segments.json").write_text("[]")
    store = jobs.JobStore(tmp_path / "db.sqlite")
    job = Job(id="j1", url="u", options=JobOptions(), created_at=0, updated_at=0, video=video, stage=Stage.done,
              timeline=_entries(SPANS))
    store.save(job)

    m = jobs.JobManager(store, cache=None)

    def load_pcm(_):
        # The user fixes the first song's name while the check is running.
        current = store.get("j1")
        current.timeline[0].song = SongRef(title="改过的名字", artist="")
        current.timeline[0].edited = True
        store.save(current)
        return _stream(SPANS)

    monkeypatch.setattr(jobs, "load_pcm", load_pcm)
    monkeypatch.setattr(voice, "load_embedder", lambda: _fake_embed)
    m.backfill_voice(audio_dir)
    await m._backfill

    saved = store.get("j1")
    assert saved.timeline[0].song.title == "改过的名字"
    assert saved.timeline[0].edited
    assert all(e.voice is not None for e in saved.timeline)
    assert saved.timeline[2].voice < voice.SUSPECT_BELOW
