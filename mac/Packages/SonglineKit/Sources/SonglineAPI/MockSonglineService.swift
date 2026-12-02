import Foundation
import SonglineCore

/// 假数据，给 SwiftUI 预览和测试用：不需要启动 Python 后端。
public struct MockSonglineService: SonglineService {
    public var sampleJobs: [Job]

    public init(jobs: [Job] = MockSonglineService.samples) {
        self.sampleJobs = jobs
    }

    public func jobs() async throws -> [Job] { sampleJobs }

    public func job(id: String) async throws -> Job {
        guard let job = sampleJobs.first(where: { $0.id == id }) else {
            throw SonglineAPIError.http(status: 404, detail: "任务不存在")
        }
        return job
    }

    public func createJob(url: String, shazam: Bool) async throws -> Job {
        Job(id: UUID().uuidString, url: url, options: .init(shazam: shazam), stage: .queued, message: "排队中",
            createdAt: Date().timeIntervalSince1970)
    }

    public func cancelJob(id: String) async throws -> Job {
        var job = try await job(id: id)
        job.stage = .cancelled
        return job
    }

    public func deleteJob(id: String) async throws {}

    public func updateEntry(jobID: String, index: Int, title: String?, artist: String?, start: Double?, end: Double?) async throws -> Job {
        var job = try await job(id: jobID)
        guard job.timeline.indices.contains(index) else { throw SonglineAPIError.http(status: 404, detail: "这首歌不存在") }
        var e = job.timeline[index]
        if let title { e.song = SongRef(title: title, artist: artist ?? e.artist) }
        if let start { e.start = start }
        if let end { e.end = end }
        e.edited = true
        e.confidence = 1
        job.timeline[index] = e
        job.timeline.sort { $0.start < $1.start }
        return job
    }

    public func deleteEntry(jobID: String, index: Int) async throws -> Job {
        var job = try await job(id: jobID)
        guard job.timeline.indices.contains(index) else { throw SonglineAPIError.http(status: 404, detail: "这首歌不存在") }
        job.timeline.remove(at: index)
        return job
    }

    public func transcript(id: String) async throws -> [Segment] {
        [
            Segment(start: 60, end: 64, text: "今夜的风悄悄月悄悄"),
            Segment(start: 64, end: 68, text: "吻你的眉梢"),
            Segment(start: 68, end: 72, text: "且把酒满倒人醉倒"),
        ]
    }

    public func events(id: String) -> AsyncThrowingStream<Job, Error> {
        let job = sampleJobs.first { $0.id == id }
        return AsyncThrowingStream { continuation in
            if let job { continuation.yield(job) }
            continuation.finish()
        }
    }

    public func setYieldMode(_ mode: YieldMode) async throws {}

    public func lookup(link: String) async throws -> LinkLookup {
        guard BiliLink.looksLikeVideo(link) || link.contains("space.bilibili.com") else {
            throw SonglineAPIError.http(status: 400, detail: "没有在链接里找到 BV 号")
        }
        let series = Self.sampleSources[0]
        let video = link.contains("space.bilibili.com") ? nil : Self.sampleVideos.first
        return LinkLookup(owner: Self.sampleOwner, video: video, source: video == nil ? nil : series, sources: Self.sampleSources)
    }

    public func videos(mid: Int, source: BiliSource, page: Int) async throws -> SourcePage {
        let size = 30
        let all = source.id == Self.sampleSources[0].id ? Self.sampleVideos : Array(Self.sampleVideos.suffix(3))
        let slice = Array(all.dropFirst((page - 1) * size).prefix(size))
        return SourcePage(videos: slice, page: page, total: all.count, hasMore: page * size < all.count)
    }

    public func audioURL(id: String) -> URL {
        URL(string: "http://127.0.0.1:8765/api/jobs/\(id)/audio")!
    }
}

extension MockSonglineService {
    public static let sampleOwner = BiliOwner(mid: 1593110520, name: "示例主播")
    public static let sampleSources = [
        BiliSource(kind: .season, id: 7, title: "直播回放合集", total: 12, sampleBvid: "BV1s6sa6aExh"),
        BiliSource(kind: .series, id: 8, title: "唱歌片段", total: 3),
    ]
    /// 2026 年 11 月到 10 月的回放，新的在前。BV1s6sa6aExh（11-19）识别完了，BV1CK1FzMEU8（11-24）正在识别。
    public static let sampleVideos: [RemoteVideo] = {
        let days: [(String, Int, Int, Int)] = [  // (bvid, 月, 日, 时长秒)
            ("BV1aa411c7m1", 11, 28, 9660), ("BV1aa411c7m2", 11, 26, 7950), ("BV1CK1FzMEU8", 11, 24, 2740),
            ("BV1s6sa6aExh", 11, 19, 4302), ("BV1aa411c7m3", 11, 17, 8300), ("BV1aa411c7m4", 11, 10, 7125),
            ("BV1aa411c7m5", 11, 5, 6900), ("BV1aa411c7m6", 10, 30, 8820), ("BV1aa411c7m7", 10, 26, 7400),
            ("BV1aa411c7m8", 10, 21, 9100), ("BV1aa411c7m9", 10, 15, 5600), ("BV1aa411c7ma", 10, 9, 8000),
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return days.map { bvid, month, day, seconds in
            let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 23))!
            return RemoteVideo(bvid: bvid, title: "2026-\(month)-\(day) 直播回放", pubdate: Int(date.timeIntervalSince1970), duration: seconds)
        }
    }()

    public static let samples: [Job] = [
        Job(
            id: "demo-1119", url: "https://www.bilibili.com/video/BV1s6sa6aExh", stage: .done, progress: 1,
            message: "完成：识别出 5 首",
            video: VideoInfo(bvid: "BV1s6sa6aExh", title: "2026-11-19 直播回放（晚上）", owner: "示例主播", duration: 4302),
            timeline: [
                TimelineEntry(start: 60, end: 290, song: SongRef(title: "小星星", artist: "汪苏泷"), confidence: 0.95),
                TimelineEntry(start: 480, end: 720, song: SongRef(title: "遇见", artist: "孙燕姿"), confidence: 0.9),
                TimelineEntry(start: 840, end: 1020, song: SongRef(title: "浪漫爱", artist: "刘瑞琦"), confidence: 0.85),
                TimelineEntry(start: 1030, end: 1052, song: SongRef(title: "窗外的雨", artist: "苏打绿"), confidence: 0.9,
                              voice: 0.24),
                TimelineEntry(start: 1100, end: 1160, song: nil, confidence: 0.4),
            ],
            createdAt: 1_795_500_000
        ),
        Job(
            id: "demo-running", url: "https://www.bilibili.com/video/BV1CK1FzMEU8", stage: .transcribing,
            progress: 0.42, message: "识别歌词 18:20 / 45:40", slowed: true,
            video: VideoInfo(bvid: "BV1CK1FzMEU8", title: "2026-11-24 直播回放", owner: "示例主播", duration: 2740),
            timeline: [
                TimelineEntry(start: 30, end: 250, song: SongRef(title: "风月吻眉梢", artist: "礼越"), confidence: 0.8),
            ],
            createdAt: 1_795_600_000
        ),
        Job(
            id: "demo-failed", url: "https://www.bilibili.com/video/BV1xx411c7mD", stage: .failed,
            error: "B 站暂时没有返回视频信息（网络不稳定，或请求太频繁被临时限制），请稍等一会儿再点「重新识别」。原因：HTTP 412",
            createdAt: 1_795_400_000
        ),
    ]
}
