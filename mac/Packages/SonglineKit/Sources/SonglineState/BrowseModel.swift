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
        guard let job = library.latestJob(bvid: video.bvid) else { return .notRecognized }
        switch job.stage {
        case .done: return .done(songs: job.timeline.count, jobID: job.id)
        case .failed, .cancelled: return .failed
        case .queued:
            let position = (library.activeJobs.firstIndex { $0.id == job.id } ?? 0) + 1
            return .queued(position: position)
        default: return .running(progress: job.progress)
        }
    }

    /// 列表里显示的视频（「只看未识别」时去掉识别过的）。
    public var shownVideos: [RemoteVideo] {
        onlyUnrecognized ? videos.filter { status(of: $0).selectable } : videos
    }

    /// 按月分组，新的在前。
    public var groups: [MonthGroup] {
        var groups: [MonthGroup] = []
        for video in shownVideos {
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
        videos.filter { if case .done = status(of: $0) { true } else { false } }.count
    }

    // MARK: - 选择

    /// 点勾选框。`extend`（按住 Shift）：从上次点的那个连选到这个。
    public func toggle(_ video: RemoteVideo, extend: Bool = false) {
        guard status(of: video).selectable else { return }
        let shown = shownVideos
        if extend, let anchor, let from = shown.firstIndex(where: { $0.bvid == anchor }),
           let to = shown.firstIndex(where: { $0.bvid == video.bvid }) {
            let range = shown[min(from, to)...max(from, to)].filter { status(of: $0).selectable }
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
        let selectable = group.videos.filter { status(of: $0).selectable }
        return !selectable.isEmpty && selectable.allSatisfy { selection.contains($0.bvid) }
    }

    /// 整月选上 / 取消。
    public func toggleMonth(_ group: MonthGroup) {
        let ids = group.videos.filter { status(of: $0).selectable }.map(\.bvid)
        if isMonthSelected(group) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    /// 选最近 n 场没识别过的。
    public func selectRecentUnrecognized(_ n: Int = 5) {
        selection = Set(videos.filter { status(of: $0).selectable }.prefix(n).map(\.bvid))
    }

    /// ⌘A：列表里能选的全选。
    public func selectAll() {
        selection = Set(shownVideos.filter { status(of: $0).selectable }.map(\.bvid))
    }

    public func clearSelection() {
        selection = []
        anchor = nil
    }

    // MARK: - 批量识别

    /// 选中的视频，按列表顺序（新的在前）。已经开始识别的不算。
    public var selectedVideos: [RemoteVideo] {
        videos.filter { selection.contains($0.bvid) && status(of: $0).selectable }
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
