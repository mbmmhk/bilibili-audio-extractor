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

    var route: Route = .recognize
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
