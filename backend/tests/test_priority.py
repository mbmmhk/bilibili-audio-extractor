from songline import priority


def test_gives_way_while_the_user_is_active_and_runs_full_speed_when_they_are_away():
    idle = [0.0]
    applied = []
    y = priority.Yielder("auto", lambda: idle[0], applied.append)
    y.tick()
    y.tick()  # no change, nothing applied again
    idle[0] = priority.IDLE_AFTER + 1
    y.tick()
    idle[0] = 3
    y.tick()
    assert applied == [True, False, True]


def test_modes():
    assert priority.wants_background("off", 0) is False
    assert priority.wants_background("always", 10_000) is True
    assert priority.wants_background("auto", None) is True  # can't tell: be polite


def test_background_priority_can_be_entered_and_left():
    import os, sys
    if sys.platform != "darwin":
        return
    priority.set_background(True)
    assert os.getpriority(os.PRIO_DARWIN_PROCESS, 0) != 0
    priority.set_background(False)
    assert os.getpriority(os.PRIO_DARWIN_PROCESS, 0) == 0


def test_the_app_can_change_the_mode_while_running(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from songline import api
    from songline.config import Settings

    applied = []
    y = priority.Yielder("auto", lambda: 1.0, applied.append)
    y._thread = object()  # pretend `serve` started it, without a real thread
    monkeypatch.setattr(priority, "controller", y)
    monkeypatch.setattr(api, "settings", Settings(data_dir=tmp_path))
    with TestClient(api.create_app()) as c:
        assert c.get("/api/priority").json() == {"mode": "auto", "background": None}
        assert c.put("/api/priority", json={"mode": "off"}).json() == {"mode": "off", "background": False}
        assert c.put("/api/priority", json={"mode": "always"}).json() == {"mode": "always", "background": True}
        assert c.put("/api/priority", json={"mode": "fast"}).status_code == 422
    assert applied == [False, True]
