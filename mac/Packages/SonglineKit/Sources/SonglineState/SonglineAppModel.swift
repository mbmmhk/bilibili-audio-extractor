import Foundation
import Observation
import SonglineAPI
import SonglineBackend
import SonglineCore
import SonglinePlayer
import SonglineStore
import SonglineUpdate

/// 把各模块串起来的总状态。App 启动时建一个，传给 `RootView`。
@MainActor @Observable
public final class SonglineAppModel {
    public let backend: BackendRuntime
    /// 我喜欢的歌、最近播放。不依赖后端，一开始就有。
    public let store: LibraryStore
    /// 后端就绪之后才有。
    public private(set) var library: LibraryModel?
    public private(set) var player: PlayerModel?
    /// 打开链接失败时的说明（比如链接不是 B 站视频），给界面显示。
    public var openError: String?
    /// 自动更新。不依赖后端。
    public let updates: UpdateModel
    /// 识别时让不让路（设置里的「识别时」）。记在 UserDefaults 里；后端就绪时和每次修改时告诉后端，马上生效。
    public var yieldMode: YieldMode {
        didSet {
            guard yieldMode != oldValue else { return }
            defaults?.set(yieldMode.rawValue, forKey: Self.yieldModeKey)
            pushYieldMode()
        }
    }

    @ObservationIgnored private let systemIntegration: Bool
    /// 上次播放的现场存在哪；nil = 不保存（预览、测试）。
    @ObservationIgnored private let sessionFile: URL?
    @ObservationIgnored private var sessionSaver: Task<Void, Never>?
    /// 后端还没就绪时收到的链接，就绪后再打开。
    @ObservationIgnored private var pendingLinks: [String] = []
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var service: (any SonglineService)?
    /// 设置存在哪；nil = 不保存（预览、测试）。
    @ObservationIgnored private let defaults: UserDefaults?
    static let yieldModeKey = "yieldMode"

    /// `checkForUpdates`：正式打包的 App 传 true；Xcode 里跑的开发版传 false，免得一直提示更新。
    public init(backend: BackendRuntime = BackendRuntime(), store: LibraryStore = LibraryStore(file: LibraryStore.standardFile()),
                sessionFile: URL? = PlaybackSession.standardFile(), checkForUpdates: Bool = false,
                defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        self.yieldMode = Self.savedYieldMode(in: defaults)
        self.backend = backend
        self.store = store
        self.updates = UpdateModel(enabled: checkForUpdates)
        self.systemIntegration = true
        self.sessionFile = sessionFile
    }

    /// 预览、测试用：直接连到假数据，不启动后端，不接入媒体键，收藏只存在内存里。
    /// 传 `sessionFile` 可以测试「接着上次播」。
    /// 传 `updates` 可以看正式版的样子（版本号、检查更新）。
    public init(previewing service: any SonglineService, sessionFile: URL? = nil, updates: UpdateModel? = nil,
                defaults: UserDefaults? = nil) {
        self.defaults = defaults
        yieldMode = Self.savedYieldMode(in: defaults)
        backend = BackendRuntime()
        store = LibraryStore(file: nil)
        self.updates = updates ?? UpdateModel(enabled: false)
        systemIntegration = false
        self.sessionFile = sessionFile
        connect(service)
    }

    /// 准备并启动后端；就绪后加载资料库。出错后可以再次调用来重试。
    public func start() async {
        Task { await updates.checkIfDue() }
        await backend.start()
        if library == nil, case let .running(url) = backend.state {
            connect(HTTPSonglineService(baseURL: url))
        }
    }

    /// App 切回前台时调用：重新读取记录，这样在命令行里的改动也能看到。
    /// 频繁切换窗口时最多每 `refreshInterval` 秒刷新一次。
    public func appDidBecomeActive(now: Date = Date()) {
        Task { await updates.checkIfDue(now: now) }
        guard let library, now.timeIntervalSince(lastRefresh) >= Self.refreshInterval else { return }
        lastRefresh = now
        Task { await library.refresh() }
    }

    static let refreshInterval: TimeInterval = 5

    /// App 退出前调用。
    public func shutdown() {
        saveSession()
        player?.pause()
        backend.stop()
    }

    // MARK: - 接着上次播

    /// 把当前的播放现场写下来。播放时每隔几秒、换歌时、退出时都会调用。
    public func saveSession() {
        guard let player, player.current != nil else { return }
        PlaybackSession(tracks: player.queue.items, position: player.queue.position, elapsed: player.elapsed,
                        mode: player.mode, volume: player.volume).save(to: sessionFile)
    }

    /// 把上次的现场装回播放器（不自动播放）。原记录被删掉的歌会略过。
    func restoreSession() {
        guard let player, player.current == nil, let session = PlaybackSession.load(from: sessionFile) else { return }
        player.mode = session.mode
        player.volume = session.volume
        var tracks: [Track] = []
        var position: Int?
        for (i, song) in session.queue.enumerated() {
            guard let track = self.tracks(for: [song]).first else { continue }
            if i == session.position { position = tracks.count }
            tracks.append(track)
        }
        guard !tracks.isEmpty else { return }
        player.prepare(tracks, startAt: position ?? 0, elapsed: position == nil ? 0 : session.elapsed)
    }

    // MARK: - 打开链接

    /// 打开外部来的链接：
    /// - `songline://open?url=<B 站链接>`（浏览器书签、其他 App 调用）
    /// - 直接是 B 站视频链接（拖进窗口或 Dock 图标）
    /// 已经识别过的视频直接打开结果，没识别过的开始识别。
    public func open(_ url: URL) {
        guard let link = Self.videoLink(in: url) else {
            openError = "不是 B 站视频链接：\(url.absoluteString)"
            return
        }
        open(link: link)
    }

    /// 打开粘贴或拖进来的文字（链接、BV 号或分享文字）。
    public func open(link text: String) {
        openError = nil
        guard let library else {
            pendingLinks.append(text)
            return
        }
        Task {
            do { try await library.open(text) } catch { openError = error.localizedDescription }
        }
    }

    /// 从 URL 里取出要识别的 B 站链接。
    nonisolated static func videoLink(in url: URL) -> String? {
        if url.scheme == "songline" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return items.first { $0.name == "url" }?.value.flatMap { BiliLink.looksLikeVideo($0) ? $0 : nil }
        }
        let text = url.absoluteString
        return BiliLink.looksLikeVideo(text) ? text : nil
    }

    // MARK: - 收藏 / 最近播放 → 可以播放的歌

    /// 把收藏或最近播放的歌对应回现在能播的歌。
    /// 原视频的识别记录被删了、或者重新识别后这首歌不见了的，会被略过。
    public func tracks(for saved: [SavedSong]) -> [Track] {
        guard let library else { return [] }
        return saved.compactMap { song in
            guard let job = library.jobs.first(where: { $0.stage == .done && $0.isVideo(bvid: song.bvid, page: song.page) })
            else { return nil }
            // 重新识别后时间可能有几秒出入：取开始时间最接近、且差距在 30 秒内的那首。
            return job.tracks
                .filter { abs($0.start - song.start) <= 30 }
                .min { abs($0.start - song.start) < abs($1.start - song.start) }
        }
    }

    // MARK: - 内部

    static func savedYieldMode(in defaults: UserDefaults?) -> YieldMode {
        defaults?.string(forKey: yieldModeKey).flatMap(YieldMode.init(rawValue:)) ?? .auto
    }

    /// 旧版后端没有这个接口，失败就算了：它本来就一直全速。
    private func pushYieldMode() {
        guard let service else { return }
        let mode = yieldMode
        Task { try? await service.setYieldMode(mode) }
    }

    /// 播放时每 5 秒记一次进度，App 意外退出也最多差几秒。
    private func startSavingSession() {
        guard sessionFile != nil, sessionSaver == nil else { return }
        sessionSaver = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.player?.isPlaying == true else { continue }
                self.saveSession()
            }
        }
    }

    private func connect(_ service: any SonglineService) {
        self.service = service
        pushYieldMode()
        let library = LibraryModel(service: service)
        self.library = library
        let player = PlayerModel(audioURL: { service.audioURL(id: $0) }, systemIntegration: systemIntegration)
        let store = self.store
        player.onTrackStart = { [weak self] track in
            store.recordPlay(track)
            self?.saveSession()
        }
        self.player = player
        if systemIntegration {
            library.onJobFinished = { [weak library] job in
                let (title, body) = FinishNotifier.content(for: job, remaining: library?.activeJobs.count ?? 0)
                Task.detached { await FinishNotifier.post(title: title, body: body, id: job.id) }
            }
        }
        Task {
            await library.refresh()
            restoreSession()
            startSavingSession()
            let links = pendingLinks
            pendingLinks = []
            links.forEach { open(link: $0) }
        }
    }
}
