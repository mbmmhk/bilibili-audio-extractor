import AppKit
import SonglinePlayer
import SonglineState
import SwiftUI

/// 窗口里的按键：空格播放/暂停（正在输入文字时不管），Esc 关闭歌词页和队列，↑ ↓ ⏎ 交给当前列表。
struct KeyboardShortcuts: NSViewRepresentable {
    var model: SonglineAppModel
    var player: PlayerModel
    var ui: UIState

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator {
        var parent: KeyboardShortcuts
        private var monitor: Any?

        init(parent: KeyboardShortcuts) { self.parent = parent }

        func install() {
            // 本地按键监听总是在主线程上回调。
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated { self?.handle(event) == true }
                return handled ? nil : event
            }
        }

        func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers.isEmpty else { return false }
            let typing = event.window?.firstResponder is NSText
            let ui = parent.ui
            switch event.keyCode {
            case 53:  // Esc
                if ui.showNowPlaying { ui.showNowPlaying = false; return true }
                if ui.showQueue { ui.showQueue = false; return true }
                if ui.isSearching, typing { ui.searchText = ""; return true }
                return false
            case 49:  // 空格
                guard !typing, parent.player.current != nil else { return false }
                parent.player.togglePlay()
                return true
            case 126: return !typing && ui.listKeyHandler?(.up) == true  // ↑
            case 125: return !typing && ui.listKeyHandler?(.down) == true  // ↓
            case 36, 76: return !typing && ui.listKeyHandler?(.enter) == true  // ⏎
            default: return false
            }
        }
    }
}

/// 菜单栏里的命令。
public struct SonglineCommands: Commands {
    var model: SonglineAppModel
    var ui: UIState { .shared }

    public init(model: SonglineAppModel) {
        self.model = model
    }

    public var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("检查更新…") {
                Task {
                    let result = await model.updates.checkNow()
                    if !result.isEmpty { ui.show(toast: result) }
                }
            }
            .disabled(!model.updates.enabled)
        }
        CommandGroup(replacing: .newItem) {
            Button("识别新回放") { ui.go(.recognize, library: model.library) }
                .keyboardShortcut("n")
                .disabled(model.library == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("搜索") { ui.focusSearchRequest += 1 }
                .keyboardShortcut("f")
                .disabled(model.library == nil)
        }
        CommandMenu("播放") {
            let player = model.player
            let hasTrack = player?.current != nil
            Button(player?.isPlaying == true ? "暂停（空格）" : "播放（空格）") { player?.togglePlay() }
                .disabled(!hasTrack)
            Button("上一首") { player?.previous() }
                .keyboardShortcut(.leftArrow)
                .disabled(!hasTrack)
            Button("下一首") { player?.next() }
                .keyboardShortcut(.rightArrow)
                .disabled(player?.queue.hasNext != true)
            Divider()
            Button(player?.mode == .songsOnly ? "关闭只听歌" : "只听歌（跳过聊天）") {
                if let player { player.mode = player.mode == .songsOnly ? .wholeStream : .songsOnly }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(player == nil)
            Button("收藏 / 取消收藏当前歌曲") {
                if let track = player?.current { model.store.toggleFavorite(track) }
            }
            .keyboardShortcut("d")
            .disabled(!hasTrack)
            Divider()
            Button(ui.showNowPlaying ? "关闭歌词" : "歌词") { ui.showNowPlaying.toggle() }
                .keyboardShortcut("l")
                .disabled(!hasTrack)
            Button(ui.showQueue ? "关闭播放队列" : "播放队列") { ui.showQueue.toggle() }
                .keyboardShortcut("j")
                .disabled(player == nil)
        }
    }
}
