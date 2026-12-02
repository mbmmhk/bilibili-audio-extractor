"""Don't make the computer sluggish while recognising.

Whisper keeps the GPU about 93% busy, which is what makes everything else stutter. While the user is at the computer
the whole backend runs at macOS background priority: the GPU and CPU go to whatever they're doing first. Once they
have been away for `IDLE_AFTER` seconds it switches back to full speed.

Measured on an M5 Pro, 10 minutes of audio: 11 s at normal priority, 16–19 s at background priority alone. With
another GPU job running at the same time, that job took 18 s next to a normal-priority backend and 11–14 s next to
a background one (as if the backend weren't there). The `utility` QoS level gave no such room, so it's background
or nothing.

`SONGLINE_YIELD`: `auto` (default) as above, `always` stays in the background, `off` never does.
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
        self.background: bool | None = None
        self._stop = threading.Event()

    def tick(self) -> None:
        want = wants_background(self.mode, self._idle())
        if want != self.background:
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

    def stop(self) -> None:
        self._stop.set()


def start(mode: str) -> Yielder | None:
    """Start yielding in a daemon thread (macOS only). Returns None when there's nothing to do."""
    if sys.platform != "darwin" or mode == "off":
        return None
    read = _idle_reader()
    y = Yielder(mode, read or (lambda: None), set_background)
    threading.Thread(target=y.run, name="songline-priority", daemon=True).start()
    return y
