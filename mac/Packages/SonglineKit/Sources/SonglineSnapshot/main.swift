// 开发工具：把 App 界面画成 PNG，方便不开窗口也能检查界面（比如在 CI 或给 AI 助手看）。
//
//   swift run SonglineSnapshot out.png                         # 假数据
//   swift run SonglineSnapshot out.png http://127.0.0.1:8765    # 连到正在运行的后端，用真实数据
//   … --job <任务 id>    选中某张歌单        … --play 2    从第 3 首开始播放（显示播放条）
//   … --size 1280x800   窗口大小            … --dark     深色模式
//   … --page favorites|recent|recognize   … --search 词   … --lyrics   … --queue
//   … --job id --fix n   只画「修正这首歌」面板（第 n 首，从 0 开始）
//   … --link 链接   识别页输入框里填上链接（看「属于合集」卡片）      … --browse   浏览页（选了 3 场）
//   … --browse-link 链接   用真实后端打开这个链接的浏览页
//   … --update   显示「有新版本」卡片      … --update-progress 0.4   显示下载中
//   … --settings   只画设置窗口
import AppKit
import SonglineAPI
import SonglineState
import SonglineUI
import SonglineUpdate
import SwiftUI

@MainActor
func main() async throws {
    var args = Array(CommandLine.arguments.dropFirst())
    func option(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        defer { args.removeSubrange(i...i + 1) }
        return args[i + 1]
    }
    let job = option("--job")
    let play = option("--play").flatMap(Int.init)
    let size = option("--size")?.split(separator: "x").compactMap { Double($0) } ?? [1280, 800]
    let page = option("--page")
    let fix = option("--fix").flatMap(Int.init)
    let search = option("--search")
    let link = option("--link")
    let browseLink = option("--browse-link")
    let updateProgress = option("--update-progress").flatMap(Double.init)
    let flags = ["--dark", "--lyrics", "--queue", "--update", "--browse", "--settings"].filter(args.contains)
    args.removeAll { flags.contains($0) }
    let dark = flags.contains("--dark")
    guard let out = args.first else {
        print("用法：SonglineSnapshot out.png [后端地址] [--job id] [--play n] [--size WxH] [--dark]")
        exit(2)
    }
    let service: any SonglineService = args.count > 1 ? HTTPSonglineService(baseURL: URL(string: args[1])!) : MockSonglineService()

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

    // 看正式版的样子：侧边栏底部显示版本号和「检查更新」（不联网）。
    let installed = InstalledApp(version: "0.1.0-dev.27", build: 27, bundleURL: URL(filePath: "/Applications/Songline.app"),
                                 bundleID: "app.songline.mac")
    let model = SonglineAppModel(previewing: service, updates: UpdateModel(installed: installed, enabled: true) {
        throw CancellationError()
    })
    if flags.contains("--update") || updateProgress != nil {
        let info = UpdateInfo(version: "0.1.0-dev.28", build: 28, url: URL(string: "https://example.com/Songline.dmg")!,
                              sha256: "", notes: "自动更新；修正「可能是放的歌」的提示")
        model.updates.preview(updateProgress.map { .downloading(info, $0) } ?? .available(info))
    }
    await model.library?.refresh()
    if let job, let library = model.library {
        library.selection = .job(job)
        if let play, let tracks = library.job(job)?.tracks, tracks.indices.contains(play) {
            model.player?.play(tracks, startAt: play)
            model.player?.pause()
        }
    }

    // 收藏几首、播几首，让「我喜欢的歌」「最近播放」有内容。
    if page == "favorites" || page == "recent", let jobs = model.library?.jobs {
        for job in jobs.prefix(3) { for track in job.tracks.prefix(3) {
            model.store.toggleFavorite(track)
            model.store.recordPlay(track)
        } }
    }
    UIState.shared.present(page: page, search: search, lyrics: flags.contains("--lyrics"), queue: flags.contains("--queue"),
                           link: link)
    if flags.contains("--browse") || browseLink != nil {
        await SnapshotScreens.browse(model: model, link: browseLink ?? "https://www.bilibili.com/video/BV1aa411c7m1")
    }
    if flags.contains("--queue"), let player = model.player, let job = model.library?.jobs.first {
        player.addToQueue(Array(job.tracks.prefix(6)))
    }

    let frame = NSRect(x: -20000, y: -20000, width: size[0], height: size[1])
    let window = SnapshotWindow(contentRect: frame, styleMask: [.titled, .fullSizeContentView, .resizable],
                                backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    let root: AnyView = fix.flatMap { i in job.flatMap { SnapshotScreens.fixSong(model: model, jobID: $0, index: i) } }
        ?? (flags.contains("--settings") ? AnyView(SettingsView(model: model).background(Color(nsColor: .windowBackgroundColor)))
            : AnyView(RootView(model: model)))
    let host = NSHostingView(rootView: root)
    host.frame = NSRect(origin: .zero, size: frame.size)
    window.contentView = host
    window.setContentSize(frame.size)
    window.orderFrontRegardless()

    // 等封面图片下载、界面布局稳定。
    for _ in 0..<40 {
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
    }
    host.display()

    // 截整个窗口内容（包括标题栏区域），和用户看到的一样：直接渲染图层树。
    window.layoutIfNeeded()
    let view = window.contentView!.superview ?? host
    view.wantsLayer = true
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let scale = window.backingScaleFactor
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                               pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.scaleBy(x: scale, y: scale)
    if !view.isFlipped {} 
    view.layer!.render(in: ctx)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: out))
    print("wrote \(out)")
    window.close()
}

/// 假装是活跃窗口，这样控件按正常（非灰掉）的样子画出来。
final class SnapshotWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

try await main()
