"""Is this the streamer singing, or a recording being played (background music, an original, someone's cover)?

Each timeline entry gets `voice`: how close its singer's voiceprint is to the stream's main voice (cosine, about
-1..1). There's no enrolment: in a singing stream most songs are sung by the streamer, so we take the voice most
entries share as hers. Entries far below the rest (under `SUSPECT_BELOW`) are shown as "maybe not sung by the
streamer" — a hint to review, never hidden automatically, because the voiceprint can't separate everything: an
original singer with a similar voice, or the streamer singing along, scores like her.

Checked on a hand-labelled stream (33 entries, 10 not hers): all background music and covers fell below 0.30,
her own songs scored 0.30 and up (one short excerpt at 0.30). The same audio gives the same scores across runs.

Model: WeSpeaker ResNet34 (VoxCeleb, large-margin finetuned), ONNX, ~26 MB, run on the CPU in a few seconds per stream.
"""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Callable, Sequence

import numpy as np

from .audio import SAMPLE_RATE
from .models import TimelineEntry

log = logging.getLogger(__name__)

MODEL_REPO = "Wespeaker/wespeaker-voxceleb-resnet34-LM"
MODEL_FILE = "voxceleb_resnet34_LM.onnx"
# Below this an entry is flagged. Clients use the same number (Swift: TimelineEntry.voiceSuspect).
SUSPECT_BELOW = 0.35
# With fewer entries there is no reliable "main voice" to compare against.
MIN_ENTRIES = 5

Embed = Callable[[np.ndarray], np.ndarray]  # 16 kHz mono float32 → speaker vector


# --- features ----------------------------------------------------------------------------------------------------

def _mel(f):
    return 1127.0 * np.log(1.0 + np.asarray(f) / 700.0)


def _mel_banks(n_mels: int = 80, n_fft: int = 512, low: float = 20.0) -> np.ndarray:
    centers = np.linspace(_mel(low), _mel(SAMPLE_RATE / 2), n_mels + 2)
    fm = _mel(np.arange(n_fft // 2) * SAMPLE_RATE / n_fft)
    banks = np.zeros((n_mels, n_fft // 2 + 1), np.float64)
    for m in range(n_mels):
        lo, c, hi = centers[m : m + 3]
        banks[m, : n_fft // 2] = np.maximum(0, np.minimum((fm - lo) / (c - lo), (hi - fm) / (hi - c)))
    return banks


_BANKS = _mel_banks()
_WINDOW = (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(400) / 399)) ** 0.85  # Kaldi's "povey" window


def fbank(wav: np.ndarray) -> np.ndarray:
    """80-dim log-mel filterbank with mean normalisation, as WeSpeaker was trained on
    (same numbers as torchaudio.compliance.kaldi.fbank with default options and no dither)."""
    x = wav.astype(np.float64) * 32768.0
    n = 1 + (len(x) - 400) // 160
    if n <= 0:
        return np.zeros((0, 80), np.float32)
    frames = x[np.arange(400)[None] + 160 * np.arange(n)[:, None]]
    frames = frames - frames.mean(1, keepdims=True)
    frames = np.concatenate([frames[:, :1] * 0.03, frames[:, 1:] - 0.97 * frames[:, :-1]], 1)  # pre-emphasis
    power = np.abs(np.fft.rfft(frames * _WINDOW, 512)) ** 2
    feats = np.log(np.maximum(power @ _BANKS.T, np.finfo(np.float32).eps))
    return (feats - feats.mean(0)).astype(np.float32)


# --- scoring -----------------------------------------------------------------------------------------------------

def clips(start: float, end: float) -> list[tuple[float, float]]:
    """Where to listen inside an entry: six 8 s windows spread over a song, or one short window for a snippet."""
    dur = end - start
    if dur < 30:
        return [(start + 1, min(8.0, max(4.0, dur - 2)))]
    return [(start + dur * q - 4, 8.0) for q in np.linspace(0.15, 0.85, 6)]


def scores(pcm: np.ndarray, timeline: Sequence[TimelineEntry], embed: Embed) -> list[float | None]:
    """Similarity of each entry's voice to the stream's main voice. All None when there are too few entries."""
    if len(timeline) < MIN_ENTRIES:
        return [None] * len(timeline)
    vectors = []
    for e in timeline:
        parts = []
        for a, length in clips(e.start, e.end):
            wav = pcm[max(0, int(a * SAMPLE_RATE)) : int((a + length) * SAMPLE_RATE)]
            if len(wav) >= SAMPLE_RATE:  # under a second says nothing
                parts.append(_unit(embed(wav)))
        vectors.append(_unit(np.mean(parts, 0)) if parts else None)
    known = [i for i, v in enumerate(vectors) if v is not None]
    if len(known) < MIN_ENTRIES:
        return [None] * len(timeline)
    E = np.array([vectors[i] for i in known])
    sim = E @ _main_voice(E, np.array([timeline[i].end - timeline[i].start for i in known]))
    out: list[float | None] = [None] * len(timeline)
    for i, s in zip(known, sim):
        out[i] = round(float(s), 3)
    return out


def _main_voice(E: np.ndarray, durations: np.ndarray, keep: float = 0.6, rounds: int = 3) -> np.ndarray:
    """The voice most entries share: a duration-weighted mean, recomputed a few times from the closest 60%
    so that background music and played recordings don't pull it away."""
    w = np.minimum(durations, 120)  # longer songs count more, but no single song dominates
    c = _unit((E * w[:, None]).sum(0))
    for _ in range(rounds):
        idx = np.argsort(-(E @ c))[: max(1, int(len(E) * keep))]
        c = _unit((E[idx] * w[idx, None]).sum(0))
    return c


def _unit(v: np.ndarray) -> np.ndarray:
    return v / (np.linalg.norm(v) + 1e-12)


# --- the model ---------------------------------------------------------------------------------------------------

_session = None


def load_embedder() -> Embed:
    """The WeSpeaker model (downloaded once from Hugging Face, ~26 MB)."""
    global _session
    if _session is None:
        import onnxruntime as ort
        from huggingface_hub import hf_hub_download

        path = Path(hf_hub_download(MODEL_REPO, MODEL_FILE))
        opts = ort.SessionOptions()
        opts.log_severity_level = 3
        _session = ort.InferenceSession(str(path), opts, providers=["CPUExecutionProvider"])
    session = _session
    name = session.get_inputs()[0].name
    return lambda wav: session.run(None, {name: fbank(wav)[None]})[0][0]


def check(pcm: np.ndarray, timeline: list[TimelineEntry], embed: Embed | None = None) -> bool:
    """Fill in `voice` on every entry. Never raises: on failure (no network for the model, …) entries stay
    unchecked and the job still finishes. Returns whether the check ran."""
    try:
        values = scores(pcm, timeline, embed or load_embedder())
    except Exception:
        log.exception("voice check failed")
        return False
    for e, v in zip(timeline, values):
        e.voice = v
    return True
