import Foundation
import Testing
import SonglineAPI
import SonglineCore
@testable import SonglineState
import SonglineUpdate

@MainActor
@Test func refreshLoadsJobsNewestFirst() async {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    #expect(library.jobs.map(\.id) == MockSonglineService.samples.map(\.id))
    #expect(library.loadError == nil)
}

@MainActor
@Test func recognizeAddsTheJobAndSelectsIt() async throws {
    let library = LibraryModel(service: MockSonglineService(jobs: []))
    try await library.recognize("分享 https://b23.tv/AbCdEf1 打开", shazam: false)
    let job = try #require(library.jobs.first)
    #expect(job.url == "https://b23.tv/AbCdEf1" && job.options.shazam == false)
    #expect(library.selection == .job(job.id))
}

@MainActor
@Test func deletingTheSelectedJobGoesBackToRecognize() async throws {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    let job = try #require(library.job("demo-1119"))
    library.selection = .job(job.id)
    try await library.delete(job)
    #expect(library.job("demo-1119") == nil)
    #expect(library.selection == .recognize)
}

@MainActor
@Test func previewModelIsReadyWithoutABackend() {
    let model = SonglineAppModel(previewing: MockSonglineService())
    #expect(model.library != nil && model.player != nil)
}

// MARK: - 第 2 步：打开链接、歌词、收藏

@MainActor
@Test func openingARecognisedVideoSelectsItInsteadOfRerunning() async throws {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    let opened = try await library.open("https://www.bilibili.com/video/BV1s6sa6aExh/?spm_id_from=333")
    #expect(opened.id == "demo-1119")
    #expect(library.jobs.count == MockSonglineService.samples.count)  // 没有新建任务
}

@MainActor
@Test func openingANewVideoStartsRecognising() async throws {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    let opened = try await library.open("https://www.bilibili.com/video/BV1NewVideo01")
    #expect(opened.stage == .queued && library.selection == .job(opened.id))
}

@MainActor
@Test func lyricsComeFromTheTranscript() async throws {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    let lyrics = try await library.lyrics(for: "demo-1119")
    #expect(lyrics.lines.first?.text == "今夜的风悄悄月悄悄")
}

@Test func readsVideoLinksFromURLs() {
    let wrapped = URL(string: "songline://open?url=https%3A%2F%2Fwww.bilibili.com%2Fvideo%2FBV1CK1FzMEU8%2F%3Fp%3D2")!
    #expect(SonglineAppModel.videoLink(in: wrapped) == "https://www.bilibili.com/video/BV1CK1FzMEU8/?p=2")
    #expect(SonglineAppModel.videoLink(in: URL(string: "https://www.bilibili.com/video/BV1CK1FzMEU8")!) != nil)
    #expect(SonglineAppModel.videoLink(in: URL(string: "songline://open?url=https%3A%2F%2Fexample.com")!) == nil)
    #expect(SonglineAppModel.videoLink(in: URL(string: "https://example.com/a")!) == nil)
}

@MainActor
@Test func savedSongsMapBackToPlayableTracks() async throws {
    let model = SonglineAppModel(previewing: MockSonglineService())
    await model.library?.refresh()
    let job = try #require(model.library?.job("demo-1119"))
    var song = job.tracks[1]
    song.start += 4  // 重新识别后时间略有出入
    model.store.toggleFavorite(song)
    let tracks = model.tracks(for: model.store.favorites)
    #expect(tracks.map(\.id) == [job.tracks[1].id])
}

@MainActor
@Test func playingASongRecordsItAsRecent() async throws {
    let model = SonglineAppModel(previewing: MockSonglineService())
    await model.library?.refresh()
    let job = try #require(model.library?.job("demo-1119"))
    model.player?.play(job.tracks, startAt: 2)
    #expect(model.store.recent.first?.title == job.tracks[2].title)
}

// MARK: - 搜索、自动刷新

/// 记录会在「别处」改变的假服务：模拟在命令行或另一个窗口里删掉了一条。
final class ChangingService: SonglineService, @unchecked Sendable {
    private let lock = NSLock()
    private var current = MockSonglineService.samples
    func remove(_ id: String) { lock.lock(); current.removeAll { $0.id == id }; lock.unlock() }
    private var mock: MockSonglineService { lock.lock(); defer { lock.unlock() }; return MockSonglineService(jobs: current) }
    func jobs() async throws -> [Job] { try await mock.jobs() }
    func job(id: String) async throws -> Job { try await mock.job(id: id) }
    func createJob(url: String, shazam: Bool) async throws -> Job { try await mock.createJob(url: url, shazam: shazam) }
    func cancelJob(id: String) async throws -> Job { try await mock.cancelJob(id: id) }
    func deleteJob(id: String) async throws {}
    func updateEntry(jobID: String, index: Int, title: String?, artist: String?, start: Double?, end: Double?) async throws -> Job {
        try await mock.updateEntry(jobID: jobID, index: index, title: title, artist: artist, start: start, end: end)
    }
    func deleteEntry(jobID: String, index: Int) async throws -> Job { try await mock.deleteEntry(jobID: jobID, index: index) }
    func transcript(id: String) async throws -> [Segment] { [] }
    func events(id: String) -> AsyncThrowingStream<Job, Error> { mock.events(id: id) }
    func audioURL(id: String) -> URL { mock.audioURL(id: id) }
    func lookup(link: String) async throws -> LinkLookup { try await mock.lookup(link: link) }
    func videos(mid: Int, source: BiliSource, page: Int) async throws -> SourcePage { try await mock.videos(mid: mid, source: source, page: page) }
    private var modes: [YieldMode] = []
    var yieldModes: [YieldMode] { lock.lock(); defer { lock.unlock() }; return modes }
    private func record(_ mode: YieldMode) { lock.lock(); modes.append(mode); lock.unlock() }
    func setYieldMode(_ mode: YieldMode) async throws { record(mode) }
}

@MainActor
@Test func yieldModeIsRememberedAndSentToTheBackend() async throws {
    let defaults = try #require(UserDefaults(suiteName: "songline-test-\(UUID().uuidString)"))
    let service = ChangingService()
    let model = SonglineAppModel(previewing: service, defaults: defaults)
    #expect(model.yieldMode == .auto)
    model.yieldMode = .off
    try await Task.sleep(for: .milliseconds(100))
    #expect(service.yieldModes == [.auto, .off])  // 连上时一次，改的时候一次
    #expect(SonglineAppModel(previewing: MockSonglineService(), defaults: defaults).yieldMode == .off)
}

@MainActor
@Test func refreshPicksUpChangesMadeElsewhere() async {
    let service = ChangingService()
    let library = LibraryModel(service: service)
    await library.refresh()
    library.selection = .job("demo-1119")
    service.remove("demo-1119")
    await library.refresh()
    #expect(library.job("demo-1119") == nil)
    #expect(library.selection == .recognize)
}

@MainActor
@Test func becomingActiveRefreshesAtMostEveryFewSeconds() async throws {
    let service = ChangingService()
    let model = SonglineAppModel(previewing: service)
    await model.library?.refresh()
    service.remove("demo-1119")
    let t0 = Date()
    model.appDidBecomeActive(now: t0)
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.library?.job("demo-1119") == nil)
    // 2 秒内再次切回：不刷新。
    service.remove("demo-failed")
    model.appDidBecomeActive(now: t0.addingTimeInterval(2))
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.library?.job("demo-failed") != nil)
}

@MainActor
@Test func searchGoesThroughTheLibrary() async {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    #expect(library.search("孙燕姿").tracks.map(\.title) == ["遇见"])
}


// MARK: - 修正歌曲、重复记录、接着上次播

@MainActor
@Test func correctingASongUpdatesThePlaylist() async throws {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    let job = try #require(library.job("demo-1119"))
    try await library.correct(job, entryAt: 3, title: "傻瓜", artist: "温岚")
    let entry = try #require(library.job("demo-1119")?.timeline[3])
    #expect(entry.title == "傻瓜" && entry.edited && !entry.needsReview)
    try await library.removeEntry(job, at: 0)
    #expect(library.job("demo-1119")?.timeline.first?.title == "遇见")
}

@MainActor
@Test func sidebarShowsEachVideoOnce() async {
    func job(_ id: String, _ bvid: String, _ stage: Stage, at t: Double) -> Job {
        Job(id: id, url: "u", stage: stage, video: VideoInfo(bvid: bvid, title: id, owner: "o", duration: 10), createdAt: t)
    }
    let jobs = [
        job("new-failed", "BV1", .failed, at: 5),   // 最新的失败了：显示旧的那条成功的
        job("old-done", "BV1", .done, at: 4),
        job("older-done", "BV1", .done, at: 3),
        job("running", "BV2", .transcribing, at: 2),
        job("only-failed", "BV3", .failed, at: 1),
    ]
    let library = LibraryModel(service: MockSonglineService(jobs: jobs))
    await library.refresh()
    #expect(library.visibleJobs.map(\.id) == ["old-done", "running", "only-failed"])
}

@MainActor
@Test func playbackResumesWhereItLeftOff() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "songline-\(UUID().uuidString)/session.json")
    let first = SonglineAppModel(previewing: MockSonglineService(), sessionFile: file)
    await first.library?.refresh()
    let job = try #require(first.library?.job("demo-1119"))
    let player = try #require(first.player)
    player.play(job.tracks, startAt: 1)
    player.mode = .wholeStream
    player.volume = 0.4
    first.saveSession()

    // 「重新打开 App」：同样的数据，新的模型。
    let second = SonglineAppModel(previewing: MockSonglineService(), sessionFile: file)
    await second.library?.refresh()
    second.restoreSession()
    let restored = try #require(second.player)
    #expect(restored.current?.title == "遇见")
    #expect(restored.queue.items.count == job.tracks.count)
    #expect(restored.mode == .wholeStream && restored.volume == 0.4)
    #expect(!restored.isPlaying)  // 不自动开始播放
}

// MARK: - 自动更新

private func installed(build: Int) -> InstalledApp {
    InstalledApp(version: "0.1.0-dev.\(build)", build: build, bundleURL: URL(filePath: "/tmp/Songline.app"), bundleID: "app.songline.mac")
}

private func feed(build: Int) -> UpdateInfo {
    UpdateInfo(version: "0.1.0-dev.\(build)", build: build, url: URL(string: "https://example.com/Songline.dmg")!, sha256: "x")
}

private struct Offline: Error {}

@MainActor @Test func offersANewerBuildAndForgetsADismissedOne() async {
    let updates = UpdateModel(installed: installed(build: 20), enabled: true) { feed(build: 25) }
    await updates.checkIfDue()
    #expect(updates.availableUpdate?.build == 25)
    updates.dismiss()
    #expect(updates.availableUpdate == nil)
}

@MainActor @Test func sameOrOlderBuildIsUpToDate() async {
    let updates = UpdateModel(installed: installed(build: 25), enabled: true) { feed(build: 25) }
    #expect(await updates.checkNow() == "已经是最新版（0.1.0-dev.25）")
    #expect(updates.availableUpdate == nil)
}

@MainActor @Test func automaticChecksAreSpacedOutAndOffInDevelopment() async {
    let counter = Counter()
    let updates = UpdateModel(installed: installed(build: 20), enabled: true) { await counter.bump(); return feed(build: 20) }
    let now = Date()
    await updates.checkIfDue(now: now)
    await updates.checkIfDue(now: now.addingTimeInterval(60))          // 太快了，不查
    await updates.checkIfDue(now: now.addingTimeInterval(7 * 3600))    // 过了 6 小时，再查
    #expect(await counter.value == 2)

    let dev = UpdateModel(installed: installed(build: 1), enabled: false) { await counter.bump(); return feed(build: 99) }
    await dev.checkIfDue()
    #expect(await counter.value == 2 && dev.availableUpdate == nil)
}

@MainActor @Test func failedChecksOnlyComplainWhenAskedFor() async {
    let updates = UpdateModel(installed: installed(build: 20), enabled: true) { throw Offline() }
    await updates.checkIfDue()
    #expect(updates.state == .idle)  // 自动检查没网：什么也不显示
    let message = await updates.checkNow()
    #expect(message.hasPrefix("检查更新失败"))
}

private actor Counter {
    var value = 0
    func bump() { value += 1 }
}
