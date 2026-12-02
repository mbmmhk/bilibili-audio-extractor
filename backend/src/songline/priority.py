"""Don't make the computer sluggish while recognising.

Whisper keeps the GPU about 93% busy, which is what makes everything else stutter. While the user is at the computer
the whole backend runs at macOS background priority: the GPU and CPU go to whatever they're doing first. Once they
have been away for `IDLE_AFTER` seconds it switches back to full speed.

Measured on an M5 Pro, 10 minutes of audio: 11 s at normal priority, 16–19 s at background priority alone. With
another GPU job running at the same time, that job took 18 s next to a normal-priority backend and 11–14 s next to
a background one (as if the backend weren't there). The `utility` QoS level gave no such room, so it's background
or nothing.

Modes: `auto` (default) as above, `always` stays in the background, `off` never does. The starting mode comes from
`SONGLINE_YIELD`; the Mac app sets the user's choice through `PUT /api/priority` (see `set_mode`).
"""

from __future__ import annotations

import ctypes
import ctypes.util
import logging
import os
import sys
import threading
from typing import Callable

log = logging.getLogger(__name__)

MODES = ("auto", "always", "off")
IDLE_AFTER = 120.0  # seconds without keyboard / mouse input before going full speed
POLL = 5.0


def _idle_reader() -> Callable[[], float] | None:
    """Seconds since the last keyboard / mouse input, or None if we can't tell."""
    try:
        lib = ctypes.CDLL(ctypes.util.find_library("ApplicationServices") or "")
        f = lib.CGEventSourceSecondsSinceLastEventType
    except (OSError, AttributeError):
        return None
    f.restype = ctypes.c_double
    f.argtypes = [ctypes.c_int32, ctypes.c_uint32]
    return lambda: f(1, 0xFFFFFFFF)  # combined session state, any input event


def set_background(on: bool) -> None:
    os.setpriority(os.PRIO_DARWIN_PROCESS, 0, os.PRIO_DARWIN_BG if on else 0)


def wants_background(mode: str, idle: float | None) -> bool:
    if mode == "off":
        return False
    if mode == "always" or idle is None:
        return True
    return idle < IDLE_AFTER


class Yielder:
    """Polls how long the user has been idle and moves the process in and out of the background."""

    def __init__(self, mode: str, idle: Callable[[], float | None], apply: Callable[[bool], None]):
        self.mode, self._idle, self._apply = mode, idle, apply
        self.background: bool | None = None  # None until the first check
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._lock = threading.Lock()  # the poll thread and the API both tick

    def set_mode(self, mode: str) -> None:
        if mode not in MODES:
            raise ValueError(f"unknown mode {mode!r}")
        self.mode = mode
        if self.running:
            self.tick()

    @property
    def running(self) -> bool:
        return self._thread is not None

    def tick(self) -> None:
        with self._lock:
            want = wants_background(self.mode, self._idle())
            if want == self.background:
                return
            self._apply(want)
            self.background = want
            log.info("priority: %s", "background (user is active)" if want else "full speed (user is away)")

    def run(self) -> None:
        while True:
            try:
                self.tick()
            except Exception:  # never take the server down over this
                log.exception("priority check failed")
            if self._stop.wait(POLL):
                return

    def start(self) -> None:
        if self._thread is None:
            self._thread = threading.Thread(target=self.run, name="songline-priority", daemon=True)
            self._thread.start()

    def stop(self) -> None:
        self._stop.set()


def _make() -> Yielder:
    from .config import settings

    mode = settings.yield_mode if settings.yield_mode in MODES else "auto"
    read = _idle_reader() if sys.platform == "darwin" else None
    return Yielder(mode, read or (lambda: None), set_background)


# The one for this process. `songline serve` starts it; until then it only remembers the mode.
controller = _make()


def start() -> None:
    """Start yielding in a daemon thread (macOS only: elsewhere there's no background priority to use)."""
    if sys.platform == "darwin":
        controller.start()
