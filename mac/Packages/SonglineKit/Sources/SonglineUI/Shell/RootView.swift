import AppKit
import SonglineAPI
import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI
import UniformTypeIdentifiers

/// App 的根界面：后端没就绪时显示首次启动页，就绪后显示播放器。
public struct RootView: View {
    var model: SonglineAppModel

    public init(model: SonglineAppModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if let library = model.library, let player = model.player {
                MainShell(model: model, library: library, player: player, ui: .shared)
                    .transition(.opacity)
            } else {
                OnboardingView(backend: model.backend) { Task { await model.start() } }
                    // 准备环境卡住、出错时也能更新到修好了的新版本。
                    .overlay(alignment: .topTrailing) {
                        UpdateCard(updates: model.updates).frame(width: 260).padding(.top, 44).padding(.trailing, 20)
                    }
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.panel, value: model.library == nil)
        .frame(minWidth: 960, minHeight: 620)
        .tint(Theme.accent)
    }
}

/// 主窗口：侧边栏 + 内容区 + 浮动播放条，歌词页和播放队列盖在上面。
struct MainShell: View {
    var model: SonglineAppModel
    var library: LibraryModel
    var player: PlayerModel
    @Bindable var ui: UIState

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model, library: library, player: player, ui: ui)
                .frame(width: Theme.sidebarWidth)
            Rectangle().fill(Theme.separator).frame(width: 1)
            ZStack(alignment: .bottom) {
                content
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
                PlayerBar(model: model, player: player, ui: ui)
                    .padding(.horizontal, Theme.playerBarInset)
                    .padding(.bottom, Theme.playerBarInset)
                if let toast = ui.toast {
                    ToastView(text: toast)
                        .padding(.bottom, Theme.playerBarHeight + Theme.playerBarInset * 2)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if ui.showQueue {
                Rectangle().fill(Theme.separator).frame(width: 1)
                QueuePanel(player: player, ui: ui)
                    .frame(width: 320)
                    .transition(.move(edge: .trailing))
            }
        }
        .overlay {
            if ui.showNowPlaying, let track = player.current {
                NowPlayingView(model: model, library: library, player: player, ui: ui, track: track)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .move(edge: .bottom).combined(with: .opacity)))
                    .zIndex(2)
            }
        }
        .overlay { if ui.dropTargeted { DropOverlay().transition(.opacity) } }
        .animation(Theme.Motion.panel, value: ui.showNowPlaying)
        .animation(Theme.Motion.panel, value: ui.showQueue)
        .animation(Theme.Motion.standard, value: ui.toast)
        .animation(Theme.Motion.hover, value: ui.dropTargeted)
        .onDrop(of: [.url, .plainText], isTargeted: $ui.dropTargeted) { providers in
            receiveDrop(providers)
        }
        .background(KeyboardShortcuts(model: model, player: player, ui: ui))
        .ignoresSafeArea()
        // 「发送到 Songline」、拖进来的链接会改选中项：跟着跳到那张歌单。
        .onChange(of: library.selection) { _, selection in followSelection(selection) }
        .onAppear {
            followSelection(library.selection)
            if !library.jobs.isEmpty { ui.restoreRoute(library: library) }
        }
        // 记录加载完后回到上次停留的页面。
        .onChange(of: library.jobs.isEmpty) { _, empty in if !empty { ui.restoreRoute(library: library) } }
        .onChange(of: model.openError) { _, error in
            if let error { ui.show(toast: error) }
        }
    }

    @ViewBuilder private var content: some View {
        if ui.isSearching {
            SearchPage(model: model, library: library, player: player, ui: ui)
        } else {
            switch ui.route {
            case .recognize:
                RecognizePage(model: model, library: library, ui: ui)
            case .favorites:
                SavedSongsPage(kind: .favorites, model: model, library: library, player: player, ui: ui)
            case .recent:
                SavedSongsPage(kind: .recent, model: model, library: library, player: player, ui: ui)
            case .browse:
                if let browse = ui.browse {
                    BrowsePage(browse: browse, library: library, ui: ui)
                } else {
                    RecognizePage(model: model, library: library, ui: ui)
                }
            case let .job(id):
                if let job = library.job(id) {
                    PlaylistPage(job: job, model: model, library: library, player: player, ui: ui)
                        .id(id)
                } else {
                    ContentUnavailableView("这张歌单不见了", systemImage: "music.note.list",
                                           description: Text("可能已经在别处被删除。"))
                }
            }
        }
    }

    private func followSelection(_ selection: LibraryModel.Selection?) {
        if case let .job(id) = selection, ui.route != .job(id) {
            ui.searchText = ""
            ui.route = .job(id)
        }
    }

    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let open: @Sendable (String) -> Void = { text in
            Task { @MainActor in
                if LibraryModel.isBrowseLink(text) {
                    // UP 主主页、合集、系列：放进识别页的输入框，出卡片去浏览。
                    ui.pendingLink = text
                    ui.go(.recognize, library: library)
                } else if BiliLink.looksLikeVideo(text) {
                    model.open(link: text)
                } else {
                    ui.show(toast: "这不是 B 站视频链接")
                }
            }
        }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in if let url { open(url.absoluteString) } }
        } else {
            _ = provider.loadObject(ofClass: String.self) { @Sendable text, _ in if let text { open(text) } }
        }
        return true
    }
}

/// 把链接拖到窗口上方时的提示。
private struct DropOverlay: View {
    var body: some View {
        ZStack {
            Theme.accent.opacity(0.08)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2.5, dash: [10, 8]))
                .padding(16)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
                Text("松手开始识别").font(.title2.bold())
                Text("识别过的视频会直接打开").foregroundStyle(.secondary)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct ToastView: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }
}

/// 半透明材质背景（侧边栏、浮动播放条用）。
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

#Preview("播放器") {
    RootView(model: SonglineAppModel(previewing: MockSonglineService()))
        .frame(width: 1200, height: 760)
}
