"""Browse an uploader's collections (合集) and series (系列) to pick replays to recognize.

Only public, unsigned endpoints are used. The uploader's full upload list and a collection's own list API answer
"-352 风控校验失败" to non-browser clients; we don't work around that. A collection's videos come from the details
of any one of its videos instead (`ugc_season`), which carries the whole collection.
"""

from __future__ import annotations

import re
import time
from urllib.parse import parse_qs, urlparse

from . import bili
from .bili import BiliError
from .models import BiliOwner, BiliSource, LinkLookup, RemoteVideo, SourcePage

_SPACE = re.compile(r"space\.bilibili\.com/(\d+)")
_VIEW = "https://api.bilibili.com/x/web-interface/view"
_CARD = "https://api.bilibili.com/x/web-interface/card"
_SOURCES = "https://api.bilibili.com/x/polymer/web-space/seasons_series_list"
_SERIES = "https://api.bilibili.com/x/series/archives"

PAGE_SIZE = 30


def parse_link(text: str) -> tuple[str, int | None, int | None]:
    """("space" | "season" | "series" | "video", uploader mid, collection / series id).

    space.bilibili.com/<mid>                                   → space
    space.bilibili.com/<mid>/channel/collectiondetail?sid=<id> → season   (older pages)
    space.bilibili.com/<mid>/channel/seriesdetail?sid=<id>     → series
    space.bilibili.com/<mid>/lists/<id>?type=season|series     → season / series (newer pages)
    anything else                                              → video (a BV id, link or share text)
    """
    m = _SPACE.search(text)
    if not m:
        return "video", None, None
    mid = int(m.group(1))
    link = re.search(r"https?://\S+", text)
    url = urlparse(link.group(0) if link else "https://" + text[m.start():].split()[0])
    qs = parse_qs(url.query)
    sid = qs.get("sid", [""])[0]
    if "collectiondetail" in url.path and sid.isdigit():
        return "season", mid, int(sid)
    if "seriesdetail" in url.path and sid.isdigit():
        return "series", mid, int(sid)
    if lm := re.search(r"/lists/(\d+)", url.path):
        kind = qs.get("type", ["season"])[0]
        return ("series" if kind == "series" else "season"), mid, int(lm.group(1))
    return "space", mid, None


async def _api(url: str, params: dict) -> dict:
    body = await bili._get_json(url, params)
    if body.get("code") != 0:
        raise BiliError(f"B 站没有返回列表：{body.get('message') or body.get('code')}")
    return body.get("data") or {}


def _https(url: str) -> str:
    return "https:" + url if url.startswith("//") else url.replace("http://", "https://", 1)


def _video(d: dict) -> RemoteVideo:
    return RemoteVideo(bvid=d["bvid"], title=d.get("title", ""), pubdate=int(d.get("pubdate") or d.get("ctime") or 0),
                       duration=int(d.get("duration") or 0), cover=_https(d.get("pic", "")))


async def owner(mid: int) -> BiliOwner:
    card = (await _api(_CARD, {"mid": mid})).get("card") or {}
    return BiliOwner(mid=mid, name=card.get("name", ""), face=_https(card.get("face", "")))


async def sources(mid: int, pages: int = 3) -> list[BiliSource]:
    """The uploader's collections, then series (up to 60 of them)."""
    seasons: list[BiliSource] = []
    series: list[BiliSource] = []
    for page in range(1, pages + 1):
        items = (await _api(_SOURCES, {"mid": mid, "page_num": page, "page_size": 20})).get("items_lists") or {}
        for s in items.get("seasons_list") or []:
            meta = s.get("meta") or {}
            sample = next((a.get("bvid") for a in s.get("archives") or [] if a.get("bvid")), None)
            seasons.append(BiliSource(kind="season", id=meta["season_id"], title=meta.get("name", ""),
                                      total=meta.get("total", 0), cover=_https(meta.get("cover", "")), sample_bvid=sample))
        for s in items.get("series_list") or []:
            meta = s.get("meta") or {}
            series.append(BiliSource(kind="series", id=meta["series_id"], title=meta.get("name", ""),
                                     total=meta.get("total", 0), cover=_https(meta.get("cover", ""))))
        page_info = items.get("page") or {}
        if page * 20 >= int(page_info.get("total") or 0):
            break
    return seasons + series


async def lookup(text: str) -> LinkLookup:
    kind, mid, source_id = parse_link(text)
    if kind == "video":
        vid, _page = await bili.resolve(text)
        params = {"bvid": vid} if isinstance(vid, str) else {"aid": vid}
        d = await _api(_VIEW, params)
        o = d.get("owner") or {}
        found = LinkLookup(owner=BiliOwner(mid=o.get("mid", 0), name=o.get("name", ""), face=_https(o.get("face", ""))),
                           video=_video(d))
        if season := d.get("ugc_season"):
            found.source = BiliSource(kind="season", id=season["id"], title=season.get("title", ""),
                                      total=season.get("ep_count", 0), cover=_https(season.get("cover", "")),
                                      sample_bvid=d["bvid"])
            _remember_season(season)
        if found.owner.mid:
            found.sources = await sources(found.owner.mid)
        return found

    found = LinkLookup(owner=await owner(mid), sources=await sources(mid))
    if source_id is not None:
        found.source = next((s for s in found.sources if s.kind == kind and s.id == source_id), None)
        if found.source is None:
            raise BiliError("没有找到这个合集或系列（可能已被删除或设为私密）")
    return found


async def videos(mid: int, source: BiliSource, page: int = 1, page_size: int = PAGE_SIZE) -> SourcePage:
    """One page of a collection or series, newest first."""
    if source.kind == "series":
        d = await _api(_SERIES, {"mid": mid, "series_id": source.id, "only_normal": "true", "sort": "desc",
                                 "pn": page, "ps": page_size})
        total = int((d.get("page") or {}).get("total") or 0)
        found = [_video(a) for a in d.get("archives") or []]
        return SourcePage(videos=found, page=page, total=total, has_more=page * page_size < total)

    episodes = await _season_episodes(source)
    start = (page - 1) * page_size
    return SourcePage(videos=episodes[start:start + page_size], page=page, total=len(episodes),
                      has_more=start + page_size < len(episodes))


# A collection is fetched whole; keep it a few minutes so paging through it doesn't ask again.
_SEASONS: dict[int, tuple[float, list[RemoteVideo]]] = {}
_SEASON_TTL = 300


def _remember_season(season: dict) -> list[RemoteVideo]:
    eps = [
        RemoteVideo(bvid=e["bvid"], title=(e.get("arc") or {}).get("title") or e.get("title", ""),
                    pubdate=int((e.get("arc") or {}).get("pubdate") or 0),
                    duration=int((e.get("arc") or {}).get("duration") or 0),
                    cover=_https((e.get("arc") or {}).get("pic", "")))
        for section in season.get("sections") or [] for e in section.get("episodes") or [] if e.get("bvid")
    ]
    eps.sort(key=lambda v: v.pubdate, reverse=True)
    _SEASONS[season["id"]] = (time.monotonic(), eps)
    return eps


async def _season_episodes(source: BiliSource) -> list[RemoteVideo]:
    cached = _SEASONS.get(source.id)
    if cached and time.monotonic() - cached[0] < _SEASON_TTL:
        return cached[1]
    if not source.sample_bvid:
        raise BiliError("这个合集暂时读不到视频列表")
    season = (await _api(_VIEW, {"bvid": source.sample_bvid})).get("ugc_season")
    if not season or season.get("id") != source.id:
        raise BiliError("这个合集暂时读不到视频列表")
    return _remember_season(season)
