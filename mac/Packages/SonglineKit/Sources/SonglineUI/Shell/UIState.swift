import SwiftUI
import Foundation
import Observation
import SonglineCore
import SonglineState

/// 只和界面有关的状态：现在在哪一页、歌词页和队列开没开、搜索词。
/// 主窗口和菜单命令共用同一份（`UIState.shared`）。
@MainActor @Observable
public final class UIState {
    public static let shared = UIState()

    enum Route: Hashable {
        case recognize
        case favorites
        case recent
        case job(String)
        /// 浏览 UP 主的合集 / 系列（`browse`）。
        case browse
    }

    var route: Route = .recognize {
        didSet { UserDefaults.standard.set(route.storageKey, forKey: Self.routeKey) }
    }
    private static let routeKey = "lastRoute"
    @ObservationIgnored private var restored = false

    /// 打开 App 时回到上次停留的页面（那张歌单还在的话）。只做一次。
    func restoreRoute(library: LibraryModel) {
        guard !restored else { return }
        restored = true
        guard route == .recognize else { return }  // 已经去了别的页面（比如打开了链接），不再跳回去
        guard let saved = UserDefaults.standard.string(forKey: Self.routeKey), let route = Route(storageKey: saved) else { return }
        if case let .job(id) = route, library.job(id) == nil { return }
        go(route, library: library)
    }
    /// 要填进识别页输入框的链接（拖进来的 UP 主主页 / 合集 / 系列链接）。识别页取走后清空。
    var pendingLink: String?
    /// 正在浏览的 UP 主（route 是 .browse 时）。
    var browse: BrowseModel?
    var searchText = ""
    var showNowPlaying = false
    var showQueue = false
    /// 有链接拖到窗口上方时为 true，显示「松手开始识别」。
    var dropTargeted = false
    /// 底部的短暂提示。
    var toast: String?
    /// 每次加一，搜索框就获得焦点（⌘F）。
    var focusSearchRequest = 0

    enum ListKey { case up, down, enter }
    /// 当前页面的歌曲列表处理 ↑ ↓ ⏎；返回 true 表示处理了。
    @ObservationIgnored var listKeyHandler: ((ListKey) -> Bool)?

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    func go(_ route: Route, library: LibraryModel?) {
        searchText = ""
        self.route = route
        switch route {
        case let .job(id): library?.selection = .job(id)
        case .recognize: library?.selection = .recognize
        default: break
        }
    }

    /// 打开浏览页：链接指向的合集 / 系列，没有就是 UP 主的第一个。
    func openBrowse(_ lookup: LinkLookup, library: LibraryModel) {
        guard let browse = BrowseModel(lookup: lookup, library: library) else { return }
        self.browse = browse
        go(.browse, library: library)
        Task { await browse.open() }
    }

    /// 给截图工具（SonglineSnapshot）用：直接打开某个页面或面板。
    public func present(page: String? = nil, search: String? = nil, lyrics: Bool = false, queue: Bool = false,
                        link: String? = nil) {
        pendingLink = link
        switch page {
        case "favorites": route = .favorites
        case "recent": route = .recent
        case "recognize": route = .recognize
        default: break
        }
        if let search { searchText = search }
        showNowPlaying = lyrics
        showQueue = queue
    }

    func show(toast message: String) {
        toast = message
        let shown = message
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if toast == shown { toast = nil }
        }
    }
}

extension UIState.Route {
    var storageKey: String {
        switch self {
        case .recognize: "recognize"
        case .favorites: "favorites"
        case .recent: "recent"
        case let .job(id): "job:\(id)"
        case .browse: "recognize"  // 浏览页要联网加载，重新打开 App 时回到识别页
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "recognize": self = .recognize
        case "favorites": self = .favorites
        case "recent": self = .recent
        case let key where key.hasPrefix("job:"): self = .job(String(key.dropFirst(4)))
        default: return nil
        }
    }
}

/// 给截图工具（SonglineSnapshot）用：单独画出某些弹出面板。
public enum SnapshotScreens {
    /// 打开浏览页（假数据里的 UP 主），并选上最近 3 场没识别的。
    @MainActor
    public static func browse(model: SonglineAppModel, link: String) async {
        guard let library = model.library, let lookup = try? await library.lookup(link) else { return }
        UIState.shared.openBrowse(lookup, library: library)
        await UIState.shared.browse?.open()
        UIState.shared.browse?.selectRecentUnrecognized(3)
    }

    @MainActor
    public static func fixSong(model: SonglineAppModel, jobID: String, index: Int) -> AnyView? {
        guard let library = model.library, let player = model.player,
              let job = library.job(jobID), job.timeline.indices.contains(index) else { return nil }
        return AnyView(FixSongSheet(job: job, index: index, library: library, player: player, ui: .shared)
            .background(Theme.canvas))
    }
}
