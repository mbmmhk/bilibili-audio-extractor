import pytest
from fastapi.testclient import TestClient

from songline import api, bili, browse
from songline.config import Settings
from songline.models import BiliSource


def test_links_to_spaces_collections_and_series():
    assert browse.parse_link("https://space.bilibili.com/42") == ("space", 42, None)
    assert browse.parse_link("看看 https://space.bilibili.com/42/upload/video 这个") == ("space", 42, None)
    assert browse.parse_link("https://space.bilibili.com/42/channel/collectiondetail?sid=7") == ("season", 42, 7)
    assert browse.parse_link("https://space.bilibili.com/42/channel/seriesdetail?sid=8") == ("series", 42, 8)
    assert browse.parse_link("https://space.bilibili.com/42/lists/9?type=season") == ("season", 42, 9)
    assert browse.parse_link("https://space.bilibili.com/42/lists/9?type=series") == ("series", 42, 9)
    assert browse.parse_link("space.bilibili.com/42/lists/9?type=series") == ("series", 42, 9)
    assert browse.parse_link("https://www.bilibili.com/video/BV1zgWq6eEQT") == ("video", None, None)
    assert browse.parse_link("BV1zgWq6eEQT") == ("video", None, None)


def _episode(bvid, pubdate, title="t"):
    return {"bvid": bvid, "title": title, "arc": {"title": title, "pubdate": pubdate, "duration": 3600, "pic": "//i0/x.jpg"}}


VIEW = {
    "code": 0,
    "data": {
        "bvid": "BV1aaaaaaaaa", "title": "11-28 回放", "pubdate": 300, "duration": 9000, "pic": "http://i0/c.jpg",
        "owner": {"mid": 42, "name": "主播", "face": "http://i0/f.jpg"},
        "ugc_season": {
            "id": 7, "title": "直播回放合集", "ep_count": 3, "cover": "//i0/s.jpg",
            "sections": [{"episodes": [_episode("BV1ccccccccc", 100), _episode("BV1aaaaaaaaa", 300)]},
                         {"episodes": [_episode("BV1bbbbbbbbb", 200)]}],
        },
    },
}
SOURCES = {
    "code": 0,
    "data": {"items_lists": {
        "page": {"total": 2},
        "seasons_list": [{"meta": {"season_id": 7, "name": "直播回放合集", "total": 3}, "archives": [{"bvid": "BV1aaaaaaaaa"}]}],
        "series_list": [{"meta": {"series_id": 8, "name": "老回放", "total": 45}}],
    }},
}


def _serve(monkeypatch, routes):
    calls = []

    async def get_json(url, params, attempts=4):
        calls.append((url.rsplit("/", 1)[1], params))
        reply = routes[url.rsplit("/", 1)[1]]
        return reply(params) if callable(reply) else reply

    monkeypatch.setattr(bili, "_get_json", get_json)
    browse._SEASONS.clear()
    return calls


@pytest.mark.asyncio
async def test_a_video_in_a_collection_offers_the_whole_collection(monkeypatch):
    calls = _serve(monkeypatch, {"view": VIEW, "seasons_series_list": SOURCES})
    found = await browse.lookup("https://www.bilibili.com/video/BV1aaaaaaaaa")
    assert found.owner.name == "主播" and found.owner.face.startswith("https://")
    assert found.video.bvid == "BV1aaaaaaaaa" and found.video.duration == 9000
    assert (found.source.kind, found.source.id, found.source.total) == ("season", 7, 3)
    assert [(s.kind, s.id) for s in found.sources] == [("season", 7), ("series", 8)]

    # The collection's episodes come with the video: paging through it asks Bilibili nothing more.
    before = len(calls)
    page = await browse.videos(42, found.source, page=1, page_size=2)
    assert [v.bvid for v in page.videos] == ["BV1aaaaaaaaa", "BV1bbbbbbbbb"]  # newest first
    assert page.total == 3 and page.has_more
    last = await browse.videos(42, found.source, page=2, page_size=2)
    assert [v.bvid for v in last.videos] == ["BV1ccccccccc"] and not last.has_more
    assert len(calls) == before


@pytest.mark.asyncio
async def test_a_collection_link_reads_its_episodes_through_a_sample_video(monkeypatch):
    calls = _serve(monkeypatch, {
        "card": {"code": 0, "data": {"card": {"name": "主播", "face": "//i0/f.jpg"}}},
        "seasons_series_list": SOURCES,
        "view": VIEW,
    })
    found = await browse.lookup("https://space.bilibili.com/42/lists/7?type=season")
    assert found.video is None and found.source.sample_bvid == "BV1aaaaaaaaa"
    page = await browse.videos(42, found.source)
    assert page.total == 3
    assert ("view", {"bvid": "BV1aaaaaaaaa"}) in calls


@pytest.mark.asyncio
async def test_series_pages_come_from_bilibili(monkeypatch):
    def archives(params):
        assert params["sort"] == "desc" and params["pn"] == 2
        return {"code": 0, "data": {"page": {"total": 45},
                                     "archives": [{"bvid": "BV1ddddddddd", "title": "老回放", "pubdate": 5, "duration": 60, "pic": "http://x"}]}}

    _serve(monkeypatch, {"archives": archives})
    page = await browse.videos(42, BiliSource(kind="series", id=8, title="老回放", total=45), page=2, page_size=30)
    assert page.total == 45 and not page.has_more and page.videos[0].cover == "https://x"


@pytest.mark.asyncio
async def test_unknown_collection_and_refusals_are_readable_errors(monkeypatch):
    _serve(monkeypatch, {"card": {"code": 0, "data": {"card": {"name": "主播"}}}, "seasons_series_list": SOURCES})
    with pytest.raises(bili.BiliError, match="没有找到"):
        await browse.lookup("https://space.bilibili.com/42/lists/99?type=season")
    _serve(monkeypatch, {"card": {"code": -352, "message": "风控校验失败"}})
    with pytest.raises(bili.BiliError, match="风控"):
        await browse.lookup("https://space.bilibili.com/42")


def test_lookup_endpoint_reports_bilibili_errors(tmp_path, monkeypatch):
    monkeypatch.setattr(api, "settings", Settings(data_dir=tmp_path))

    async def refuse(text):
        raise bili.BiliError("B 站没有返回列表：风控校验失败")

    monkeypatch.setattr(browse, "lookup", refuse)
    with TestClient(api.create_app()) as c:
        r = c.get("/api/bili/lookup", params={"url": "https://space.bilibili.com/42"})
        assert r.status_code == 400 and "风控" in r.json()["detail"]
