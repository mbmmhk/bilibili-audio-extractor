import Foundation
import Testing
import SonglineAPI
import SonglineCore
@testable import SonglineState

/// 假数据：12 场回放（11 月 7 场、10 月 5 场）。11-19 那场识别完了（BV1s6sa6aExh），11-24 正在识别（BV1CK1FzMEU8）。
@MainActor
private func browsing() async throws -> (BrowseModel, LibraryModel) {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    let lookup = try await library.service.lookup(link: "https://www.bilibili.com/video/BV1aa411c7m1")
    let browse = try #require(BrowseModel(lookup: lookup, library: library))
    await browse.open()
    return (browse, library)
}

@MainActor @Test func opensTheCollectionTheLinkIsInAndGroupsByMonth() async throws {
    let (browse, _) = try await browsing()
    #expect(browse.owner.name == "示例主播")
    #expect(browse.source?.title == "直播回放合集")
    #expect(browse.videos.count == 12 && !browse.hasMore)
    #expect(browse.groups.map(\.title) == ["2026 年 11 月", "2026 年 10 月"])
    #expect(browse.groups.map(\.videos.count) == [7, 5])
}

@MainActor @Test func showsWhatIsAlreadyRecognized() async throws {
    let (browse, _) = try await browsing()
    let done = browse.videos.first { $0.bvid == "BV1s6sa6aExh" }!
    let running = browse.videos.first { $0.bvid == "BV1CK1FzMEU8" }!
    #expect(browse.status(of: done) == .done(songs: 5, jobID: "demo-1119"))
    #expect(browse.status(of: running) == .running(progress: 0.42))
    #expect(browse.status(of: browse.videos[0]) == .notRecognized)
    #expect(browse.recognizedCount == 1)

    browse.onlyUnrecognized = true
    #expect(browse.shownVideos.count == 10)
}

@MainActor @Test func selectingSkipsWhatIsAlreadyRecognizedOrRunning() async throws {
    let (browse, _) = try await browsing()
    browse.selectRecentUnrecognized(5)
    // 最新的 5 场里 11-24（识别中）和 11-19（识别完）跳过，往后补。
    #expect(browse.selectedVideos.map(\.bvid) == ["BV1aa411c7m1", "BV1aa411c7m2", "BV1aa411c7m3", "BV1aa411c7m4", "BV1aa411c7m5"])

    browse.clearSelection()
    let running = browse.videos.first { $0.bvid == "BV1CK1FzMEU8" }!
    browse.toggle(running)
    #expect(browse.selection.isEmpty)
}

@MainActor @Test func shiftClickSelectsARangeAndMonthsToggleWhole() async throws {
    let (browse, _) = try await browsing()
    browse.toggle(browse.videos[0])
    browse.toggle(browse.videos[5], extend: true)
    // 第 0～5 场里能选的：去掉识别中和识别完的两场。
    #expect(browse.selection.count == 4)

    browse.clearSelection()
    let october = browse.groups[1]
    browse.toggleMonth(october)
    #expect(browse.isMonthSelected(october) && browse.selection.count == 5)
    browse.toggleMonth(october)
    #expect(browse.selection.isEmpty)
}

@MainActor @Test func estimatesTimeAndSpaceBeforeStarting() async throws {
    let (browse, _) = try await browsing()
    browse.toggle(browse.videos[0])  // 9660 秒 ≈ 2.7 小时
    #expect(browse.selectedSeconds == 9660)
    #expect(browse.estimatedMinutes == 9)
    #expect(browse.estimatedMegabytes == 201)
}

@MainActor @Test func recognizingSelectedQueuesThemNewestFirstWithoutLeavingThePage() async throws {
    let (browse, library) = try await browsing()
    library.selection = .recognize
    browse.selectRecentUnrecognized(3)
    let added = await browse.recognizeSelected()
    #expect(added == 3)
    #expect(browse.selection.isEmpty && browse.error == nil)
    #expect(library.selection == .recognize)  // 不跳走
    // 刚加入、还没解析出视频信息的，按链接里的 BV 号也能对上「排队中」。
    #expect(browse.status(of: browse.videos[0]) != .notRecognized)
    #expect(library.activeJobs.count == 4)  // 原来就在识别的 1 场 + 新加的 3 场
}

@MainActor @Test func aFinishedJobIsMarkedNewUntilOpened() async throws {
    let library = LibraryModel(service: MockSonglineService())
    await library.refresh()
    var finished: [String] = []
    library.onJobFinished = { finished.append($0.id) }
    var running = try #require(library.job("demo-running"))
    running.stage = .done
    library.receive(running)
    #expect(finished == ["demo-running"])
    #expect(library.unseenFinished == ["demo-running"])
    library.selection = .job("demo-running")
    #expect(library.unseenFinished.isEmpty)
}

@Test func finishNotificationSaysHowManySongsAndWhatIsLeft() {
    var job = MockSonglineService.samples[0]
    #expect(FinishNotifier.content(for: job, remaining: 2) == ("2026-11-19 直播回放（晚上）识别完成", "识别出 5 首。还有 2 场在排队。"))
    job.timeline = []
    #expect(FinishNotifier.content(for: job, remaining: 0).body == "没有识别出歌。队列里的回放都识别完了。")
}

@MainActor @Test func statusesMatchTheLibraryAndNumberTheQueue() async throws {
    let (browse, library) = try await browsing()
    browse.selectRecentUnrecognized(3)
    await browse.recognizeSelected()
    // 一次算完的状态和逐个查记录的结果一致。
    for video in browse.videos {
        let job = library.latestJob(bvid: video.bvid)
        #expect((browse.statuses[video.bvid] == nil) == (job == nil))
    }
    let positions = browse.videos.compactMap { video -> Int? in
        if case let .queued(position) = browse.status(of: video) { position } else { nil }
    }
    #expect(positions.sorted() == Array(2...4))  // 第 1 个是原来就在识别的那场
    #expect(BrowseModel.bvid(in: "https://www.bilibili.com/video/BV1aa411c7m1?p=1") == "BV1aa411c7m1")
    #expect(BrowseModel.bvid(in: "https://b23.tv/abc") == nil)
}
