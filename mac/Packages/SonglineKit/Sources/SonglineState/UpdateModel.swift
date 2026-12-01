import AppKit
import Foundation
import Observation
import SonglineUpdate

/// 自动更新：启动后、切回 App 时（最多每 6 小时一次）看看 `mac-latest` 有没有新版本，有就在界面上提示，
/// 用户点「更新」后下载、核对，退出并换上新版本再打开。
@MainActor @Observable
public final class UpdateModel {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateInfo)
        /// 0...1
        case downloading(UpdateInfo, Double)
        /// 新版本已经准备好，马上重启。
        case installing(UpdateInfo)
        case failed(String)
    }

    public private(set) var state: State = .idle
    /// 上次点「更新」失败的原因（下载断了、校验不对、没权限……）。提示卡片上显示，可以再点一次。
    public private(set) var installError: String?
    public let installed: InstalledApp
    /// 开发版（Debug）、预览、测试不检查更新。
    public let enabled: Bool

    @ObservationIgnored private let fetch: @Sendable () async throws -> UpdateInfo
    @ObservationIgnored private var lastCheck = Date.distantPast
    @ObservationIgnored private var dismissedBuild: Int?

    static let checkInterval: TimeInterval = 6 * 3600

    public init(installed: InstalledApp = .current(), enabled: Bool,
                fetch: @escaping @Sendable () async throws -> UpdateInfo = { try await UpdateFeed.fetch() }) {
        self.installed = installed
        self.enabled = enabled
        self.fetch = fetch
    }

    /// 有新版本、而且用户没点「以后再说」。
    public var availableUpdate: UpdateInfo? {
        switch state {
        case let .available(info) where info.build != dismissedBuild: info
        case let .downloading(info, _), let .installing(info): info
        default: nil
        }
    }

    /// 自动检查：距离上次超过 6 小时才查。查不到（没网）就安静地算了。
    public func checkIfDue(now: Date = Date()) async {
        guard enabled, now.timeIntervalSince(lastCheck) >= Self.checkInterval, !isBusy else { return }
        await check(manual: false, now: now)
    }

    /// 菜单里的「检查更新…」：结果（包括出错）都要告诉用户。返回给界面显示的一句话。
    @discardableResult
    public func checkNow() async -> String {
        await check(manual: true, now: Date())
        switch state {
        case let .available(info): return "有新版本 \(info.version)"
        case .upToDate: return "已经是最新版（\(installed.version)）"
        case let .failed(message): return message
        default: return ""
        }
    }

    /// 预览、截图用：直接摆出某个状态（不联网）。
    public func preview(_ state: State, installError: String? = nil) {
        self.state = state
        self.installError = installError
    }

    /// 「以后再说」：这个版本不再提示，下一个新版本出来还会提示。
    public func dismiss() {
        if case let .available(info) = state { dismissedBuild = info.build }
    }

    /// 下载、核对、换新并重启。
    public func install() async {
        guard case let .available(info) = state else { return }
        let installer = UpdateInstaller(app: installed)
        installError = nil
        state = .downloading(info, 0)
        do {
            try await installer.prepare(info) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, case .downloading = self.state else { return }
                    self.state = .downloading(info, fraction)
                }
            }
            state = .installing(info)
            try installer.relaunch()
            NSApp.terminate(nil)
        } catch {
            installError = error.localizedDescription
            state = .available(info)
        }
    }

    private var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    private func check(manual: Bool, now: Date) async {
        guard !isBusy else { return }
        lastCheck = now
        let before = state
        state = .checking
        do {
            let info = try await fetch()
            state = info.isNewer(than: installed.build) ? .available(info) : .upToDate
        } catch {
            // 自动检查失败不打扰用户（多半是没网），保持原来的样子。
            state = manual ? .failed("检查更新失败：\(error.localizedDescription)") : before
        }
    }
}
