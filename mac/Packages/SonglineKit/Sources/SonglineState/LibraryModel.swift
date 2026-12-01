import Foundation
import Observation
import SonglineAPI
import SonglineCore

/// 资料库：所有直播回放（歌单），以及侧边栏当前选中了什么。
@MainActor @Observable
public final class LibraryModel {
    public enum Selection: Hashable {
        case recognize
        case job(String)
    }

    public private(set) var jobs: [Job] = []
    public var selection: Selection? = .recognize {
        didSet { if case let .job(id) = selection { unseenFinished.remove(id) } }
    }
    public private(set) var loadError: String?
    /// 这次打开 App 后识别完、还没点开看过的记录（侧边栏标「新」）。
    public private(set) var unseenFinished: Set<String> = []
    /// 有一场识别完了（成功的）。用来发系统通知。
    @ObservationIgnored public var onJobFinished: ((Job) -> Void)?

    public let service: any SonglineService
    /// 正在跟踪实时进度的任务。
    @ObservationIgnored private var watchers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lyricsCache: [String: Lyrics] = [:]

    public init(service: any SonglineService) {
        self.service = service
    }

    public func job(_ id: String) -> Job? { jobs.first { $0.id == id } }

    /// 侧边栏显示的记录：同一个视频（同一 P）识别过好几次时只显示一条——
    /// 优先最新的那条正常的（识别完或正在识别），都失败了才显示最新失败的那条。
    public var visibleJobs: [Job] {
        var chosen: [String: Job] = [:]
        for job in jobs {
            guard let v = job.video else { continue }
            let key = "\(v.bvid)#\(v.page)"
            if let current = chosen[key], !current.isBroken || job.isBroken { continue }
            chosen[key] = job
        }
        return jobs.filter { job in
            guard let v = job.video else { return true }
            return chosen["\(v.bvid)#\(v.page)"]?.id == job.id
        }
    }

    /// 人工修正一首歌（歌名、原唱、起止时间；传 nil 的不变）。
    public func correct(_ job: Job, entryAt index: Int, title: String? = nil, artist: String? = nil,
                        start: Double? = nil, end: Double? = nil) async throws {
        let updated = try await service.updateEntry(jobID: job.id, index: index, title: title, artist: artist,
                                                    start: start, end: end)
        lyricsCache[job.id] = nil
        upsert(updated)
    }

    /// 把一段从歌单里去掉（其实不是歌）。
    public func removeEntry(_ job: Job, at index: Int) async throws {
        upsert(try await service.deleteEntry(jobID: job.id, index: index))
    }

    /// 重新读取所有记录（在命令行里新建、删除的也会出现）。
    public func refresh() async {
        do {
            jobs = try await service.jobs()
            loadError = nil
            // 选中的那条在别处被删掉了，回到识别页。
            if case let .job(id) = selection, job(id) == nil { selection = .recognize }
            jobs.filter { !$0.isFinished }.forEach(watch)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// 识别一个新视频。`text` 可以是链接、BV 号或分享文字。
    public func recognize(_ text: String, shazam: Bool) async throws {
        let job = try await enqueue(text, shazam: shazam)
        selection = .job(job.id)
    }

    /// 加进识别队列，但不跳过去（批量识别用）。后端一次识别一场，按加入的顺序。
    @discardableResult
    public func enqueue(_ text: String, shazam: Bool) async throws -> Job {
        let job = try await service.createJob(url: BiliLink.extract(from: text), shazam: shazam)
        upsert(job)
        watch(job)
        return job
    }

    /// 还没识别完的（排队中、识别中），按排队顺序：先加入的在前。
    public var activeJobs: [Job] {
        jobs.filter { !$0.isFinished }.sorted { $0.createdAt < $1.createdAt }
    }

    /// 这个视频（第 1 P）最近的那条识别记录：正常的优先，都失败了才给失败的。
    /// 刚加进队列、还没解析出视频信息的，按链接里的 BV 号对上。
    public func latestJob(bvid: String, page: Int = 1) -> Job? {
        let matching = jobs.filter { $0.isVideo(bvid: bvid, page: page) || ($0.video == nil && $0.url.contains(bvid)) }
        return matching.first { !$0.isBroken } ?? matching.first
    }

    /// 打开一个 B 站视频：已经识别完的直接选中它，没有的才新建识别。
    /// 返回打开的那条记录。（浏览器书签、拖进来的链接、`songline://` 都走这里。）
    @discardableResult
    public func open(_ text: String, shazam: Bool = true) async throws -> Job {
        if let (bvid, page) = BiliLink.video(in: text),
           let done = jobs.first(where: { $0.stage == .done && $0.isVideo(bvid: bvid, page: page) }) {
            selection = .job(done.id)
            return done
        }
        try await recognize(text, shazam: shazam)
        guard case let .job(id) = selection, let job = job(id) else { throw CancellationError() }
        return job
    }

    /// 一个链接（视频、UP 主主页、合集、系列）属于谁、在哪个合集里，以及 UP 主有哪些合集和系列。
    public func lookup(_ link: String) async throws -> LinkLookup {
        try await service.lookup(link: link)
    }

    /// 链接是不是 UP 主主页、合集或系列（不是单个视频）：这种只能浏览，不能直接识别。
    public nonisolated static func isBrowseLink(_ text: String) -> Bool {
        text.contains("space.bilibili.com/")
    }

    /// 跨所有歌单搜歌名、原唱、歌单标题、UP 主。空格分开的每个词都要匹配上。
    public func search(_ query: String) -> SearchResults {
        Search.run(query, in: jobs)
    }

    /// 一场回放的歌词（语音转写）。识别完的会缓存；识别中的每次重新取，因为还在增加。
    public func lyrics(for jobID: String) async throws -> Lyrics {
        if let cached = lyricsCache[jobID] { return cached }
        let lyrics = Lyrics(segments: try await service.transcript(id: jobID))
        if job(jobID)?.stage == .done { lyricsCache[jobID] = lyrics }
        return lyrics
    }

    public func rerun(_ job: Job) async throws {
        try await recognize(job.url, shazam: job.options.shazam)
    }

    public func cancel(_ job: Job) async {
        if let updated = try? await service.cancelJob(id: job.id) { upsert(updated) }
    }

    public func delete(_ job: Job) async throws {
        try await service.deleteJob(id: job.id)
        watchers.removeValue(forKey: job.id)?.cancel()
        lyricsCache[job.id] = nil
        jobs.removeAll { $0.id == job.id }
        if selection == .job(job.id) { selection = .recognize }
    }

    // MARK: - 实时进度

    private func watch(_ job: Job) {
        guard watchers[job.id] == nil, !job.isFinished else { return }
        let id = job.id
        let service = self.service
        watchers[id] = Task { [weak self] in
            // 连接断了就隔几秒重连，直到任务结束。
            while !Task.isCancelled {
                do {
                    for try await update in service.events(id: id) { self?.upsert(update) }
                } catch {}
                guard let latest = try? await service.job(id: id) else { break }
                self?.upsert(latest)
                if latest.isFinished { break }
                try? await Task.sleep(for: .seconds(2))
            }
            self?.watchers[id] = nil
        }
    }

    /// 收到一条记录的新状态（测试里用来模拟后端推送）。
    func receive(_ job: Job) { upsert(job) }

    private func upsert(_ job: Job) {
        if let i = jobs.firstIndex(where: { $0.id == job.id }) {
            if !jobs[i].isFinished, job.stage == .done {
                if selection != .job(job.id) { unseenFinished.insert(job.id) }
                jobs[i] = job
                onJobFinished?(job)
                return
            }
            jobs[i] = job
        } else {
            jobs.insert(job, at: 0)
        }
    }
}
