import Foundation
import Observation
import SonglineAPI
import SonglineCore

/// 浏览一个 UP 主的合集 / 系列，挑几场回放批量识别。
///
/// 只用 B 站公开的列表：合集和系列。UP 主的全部投稿列表有风控，不读。
@MainActor @Observable
public final class BrowseModel {
    /// 一场回放现在的状态（从资料库里的识别记录算出来）。
    public enum Status: Equatable {
        case notRecognized
        case queued(position: Int)
        case running(progress: Double)
        case done(songs: Int, jobID: String)
        case failed

        /// 还能选来识别：没识别过，或者上次失败了。
        public var selectable: Bool {
            switch self {
            case .notRecognized, .failed: true
            default: false
            }
        }
    }

    /// 同一个月的回放。
    public struct MonthGroup: Identifiable, Equatable {
        public var id: String
        public var title: String
        public var videos: [RemoteVideo]
    }

    public let owner: BiliOwner
    public private(set) var sources: [BiliSource]
    public private(set) var source: BiliSource?
    /// 已经加载的视频，新的在前。
    public private(set) var videos: [RemoteVideo] = []
    public private(set) var total = 0
    public private(set) var hasMore = false
    public private(set) var loading = false
    public private(set) var error: String?

    /// 选中的视频（BV 号）。
    public var selection: Set<String> = []
    /// 只看没识别过的。
    public var onlyUnrecognized = false
    /// 批量识别时也做音频指纹核对（更准，但慢，而且 Shazam 会限流）。
    public var shazam = false

    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private var page = 0
    /// Shift 连选的起点。
    @ObservationIgnored private var anchor: String?

    /// `lookup` 必须有 UP 主。打开它指向的合集 / 系列，没有就打开第一个。
    public init?(lookup: LinkLookup, library: LibraryModel) {
        guard let owner = lookup.owner else { return nil }
        self.owner = owner
        self.library = library
        var sources = lookup.sources
        if let source = lookup.source, !sources.contains(where: { $0.key == source.key }) { sources.insert(source, at: 0) }
        self.sources = sources
        self.source = lookup.source ?? sources.first
    }

    // MARK: - 加载

    /// 换一个合集 / 系列（或者重新加载当前的）。
    public func open(_ source: BiliSource? = nil) async {
        if let source { self.source = source }
        videos = []
        total = self.source?.total ?? 0
        hasMore = false
        page = 0
        anchor = nil
        await loadMore()
    }

    public func loadMore() async {
        guard let source, !loading, page == 0 || hasMore else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let next = try await library.service.videos(mid: owner.mid, source: source, page: page + 1)
            guard source == self.source else { return }  // 加载时换了来源
            let known = Set(videos.map(\.bvid))
            videos += next.videos.filter { !known.contains($0.bvid) }
            total = next.total
            hasMore = next.hasMore
            page = next.page
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - 状态和分组

    public func status(of video: RemoteVideo) -> Status {
        statuses[video.bvid] ?? .notRecognized
    }

    /// 已加载的每场回放的状态（按 BV 号），一次把识别记录过一遍算完。
    /// 列表里每行、每个月份头都要查状态，一个个查（每次都扫一遍全部记录、再排一次队）在排队很多时会让滚动卡顿。
    public var statuses: [String: Status] {
        let wanted = Set(videos.map(\.bvid))
        // 和 LibraryModel.latestJob 一样：正常的优先，都失败了才给失败的；刚加进队列、还没解析出视频信息的按链接里的 BV 号对上。
        var latest: [String: Job] = [:]
        for job in library.jobs {
            let key = job.video.map { $0.page == 1 ? $0.bvid : nil } ?? Self.bvid(in: job.url)
            guard let key, wanted.contains(key) else { continue }
            if let existing = latest[key], !existing.isBroken || job.isBroken { continue }
            latest[key] = job
        }
        var positions: [String: Int] = [:]
        for (i, job) in library.activeJobs.enumerated() { positions[job.id] = i + 1 }

        return latest.mapValues { job in
            switch job.stage {
            case .done: .done(songs: job.timeline.count, jobID: job.id)
            case .failed, .cancelled: .failed
            case .queued: .queued(position: positions[job.id] ?? 1)
            default: .running(progress: job.progress)
            }
        }
    }

    /// 链接里的 BV 号（「BV」加 10 位字母数字）。
    static func bvid(in url: String) -> String? {
        guard let range = url.range(of: #"BV[0-9A-Za-z]{10}"#, options: .regularExpression) else { return nil }
        return String(url[range])
    }

    /// 列表里显示的视频（「只看未识别」时去掉识别过的）。
    public var shownVideos: [RemoteVideo] {
        shownVideos(statuses)
    }

    private func shownVideos(_ statuses: [String: Status]) -> [RemoteVideo] {
        onlyUnrecognized ? videos.filter { (statuses[$0.bvid] ?? .notRecognized).selectable } : videos
    }

    /// 按月分组，新的在前。
    public var groups: [MonthGroup] {
        groups(statuses)
    }

    /// 同上，状态由调用方一次算好传进来（界面一次刷新里要用好几次）。
    public func groups(_ statuses: [String: Status]) -> [MonthGroup] {
        var groups: [MonthGroup] = []
        for video in shownVideos(statuses) {
            let parts = Calendar.current.dateComponents([.year, .month], from: video.date)
            let id = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
            if groups.last?.id == id {
                groups[groups.count - 1].videos.append(video)
            } else {
                groups.append(MonthGroup(id: id, title: "\(parts.year ?? 0) 年 \(parts.month ?? 0) 月", videos: [video]))
            }
        }
        return groups
    }

    /// 已经识别过几场（在已加载的里面）。
    public var recognizedCount: Int {
        statuses.values.count { if case .done = $0 { true } else { false } }
    }

    // MARK: - 选择

    /// 点勾选框。`extend`（按住 Shift）：从上次点的那个连选到这个。
    public func toggle(_ video: RemoteVideo, extend: Bool = false) {
        let statuses = statuses
        func selectable(_ v: RemoteVideo) -> Bool { (statuses[v.bvid] ?? .notRecognized).selectable }
        guard selectable(video) else { return }
        let shown = shownVideos(statuses)
        if extend, let anchor, let from = shown.firstIndex(where: { $0.bvid == anchor }),
           let to = shown.firstIndex(where: { $0.bvid == video.bvid }) {
            let range = shown[min(from, to)...max(from, to)].filter(selectable)
            let select = selection.contains(anchor)
            for v in range { if select { selection.insert(v.bvid) } else { selection.remove(v.bvid) } }
        } else if selection.contains(video.bvid) {
            selection.remove(video.bvid)
        } else {
            selection.insert(video.bvid)
        }
        anchor = video.bvid
    }

    /// 这个月能选的是不是都选了。
    public func isMonthSelected(_ group: MonthGroup) -> Bool {
        isMonthSelected(group, statuses)
    }

    public func isMonthSelected(_ group: MonthGroup, _ statuses: [String: Status]) -> Bool {
        let selectable = group.videos.filter { (statuses[$0.bvid] ?? .notRecognized).selectable }
        return !selectable.isEmpty && selectable.allSatisfy { selection.contains($0.bvid) }
    }

    /// 整月选上 / 取消。
    public func toggleMonth(_ group: MonthGroup) {
        let statuses = statuses
        let ids = group.videos.filter { (statuses[$0.bvid] ?? .notRecognized).selectable }.map(\.bvid)
        if isMonthSelected(group, statuses) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    /// 选最近 n 场没识别过的。
    public func selectRecentUnrecognized(_ n: Int = 5) {
        let statuses = statuses
        selection = Set(videos.filter { (statuses[$0.bvid] ?? .notRecognized).selectable }.prefix(n).map(\.bvid))
    }

    /// ⌘A：列表里能选的全选。
    public func selectAll() {
        let statuses = statuses
        selection = Set(shownVideos(statuses).filter { (statuses[$0.bvid] ?? .notRecognized).selectable }.map(\.bvid))
    }

    public func clearSelection() {
        selection = []
        anchor = nil
    }

    // MARK: - 批量识别

    /// 选中的视频，按列表顺序（新的在前）。已经开始识别的不算。
    public var selectedVideos: [RemoteVideo] {
        guard !selection.isEmpty else { return [] }
        let statuses = statuses
        return videos.filter { selection.contains($0.bvid) && (statuses[$0.bvid] ?? .notRecognized).selectable }
    }

    public var selectedSeconds: Int { selectedVideos.reduce(0) { $0 + $1.duration } }
    public var estimatedMinutes: Int { RecognitionEstimate.minutes(forAudioSeconds: selectedSeconds) }
    public var estimatedMegabytes: Int { RecognitionEstimate.megabytes(forAudioSeconds: selectedSeconds) }

    /// 把选中的都加进识别队列（新的先识别）。返回加进去了几场；有失败的会写进 `error`。
    @discardableResult
    public func recognizeSelected() async -> Int {
        let picked = selectedVideos
        var added = 0
        var failures: [String] = []
        for video in picked {
            do {
                try await library.enqueue(video.url, shazam: shazam)
                selection.remove(video.bvid)
                added += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        anchor = nil
        error = failures.isEmpty ? nil : "有 \(failures.count) 场没能加入识别：\(failures[0])"
        return added
    }
}
