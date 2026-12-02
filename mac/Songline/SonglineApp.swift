import AppKit
import SonglineState
import SonglineUI
import SwiftUI

// App 本体只负责组装，正经代码都在 Packages/SonglineKit 里（见 ARCHITECTURE.md）。

@main
struct SonglineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Songline", id: "main") {
            RootView(model: delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
        .commands { SonglineCommands(model: delegate.model) }

        // 设置窗口（⌘,）。
        Settings {
            SettingsView(model: delegate.model)
        }

        // 菜单栏迷你播放器。
        MenuBarExtra("Songline", systemImage: "waveform") {
            MiniPlayer(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if DEBUG
    // 在 Xcode 里跑的开发版不检查更新。
    let model = SonglineAppModel(checkForUpdates: false)
    #else
    let model = SonglineAppModel(checkForUpdates: true)
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await model.start() }
    }

    /// 切回 App 时刷新记录（在命令行里的改动也能看到）。
    func applicationDidBecomeActive(_ notification: Notification) {
        model.appDidBecomeActive()
    }

    /// 退出 App 时一并关掉后台的识别服务。
    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    /// songline://open?url=… 或者别的方式交给 App 的 B 站链接。
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(model.open)
    }

    /// 关掉窗口后继续播放（菜单栏里还能控制）；点 Dock 图标会重新打开窗口。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
