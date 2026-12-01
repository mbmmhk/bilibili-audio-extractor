import SwiftUI
import Foundation
import Observation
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
        guard let saved = UserDefaults.standard.string(forKey: Self.routeKey), let route = Route(storageKey: saved) else { return }
        if case let .job(id) = route, library.job(id) == nil { return }
        go(route, library: library)
    }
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

    /// 给截图工具（SonglineSnapshot）用：直接打开某个页面或面板。
    public func present(page: String? = nil, search: String? = nil, lyrics: Bool = false, queue: Bool = false) {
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
    @MainActor
    public static func fixSong(model: SonglineAppModel, jobID: String, index: Int) -> AnyView? {
        guard let library = model.library, let player = model.player,
              let job = library.job(jobID), job.timeline.indices.contains(index) else { return nil }
        return AnyView(FixSongSheet(job: job, index: index, library: library, player: player, ui: .shared)
            .background(Theme.canvas))
    }
}
