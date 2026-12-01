import Foundation

/// 最新版本的说明：CI 每次合并到 master 后和 .dmg 一起发布到 `mac-latest`（见 .github/workflows/ci.yml）。
public struct UpdateInfo: Codable, Sendable, Equatable {
    /// 显示用的版本号，例如 0.1.0-dev.25。
    public var version: String
    /// 构建号（CI 的运行编号），只增不减；App 的 CFBundleVersion 就是它。比较新旧只看它。
    public var build: Int
    /// .dmg 的下载地址。
    public var url: URL
    /// .dmg 的 SHA-256，下载后核对，防止下到一半或被替换。
    public var sha256: String
    /// 这一版改了什么（合并时的提交标题）。
    public var notes: String

    public init(version: String, build: Int, url: URL, sha256: String, notes: String = "") {
        self.version = version
        self.build = build
        self.url = url
        self.sha256 = sha256
        self.notes = notes
    }

    /// 比正在用的这一版新吗？
    public func isNewer(than currentBuild: Int) -> Bool { build > currentBuild }
}

/// 正在运行的这个 App 是哪一版、装在哪。
public struct InstalledApp: Sendable, Equatable {
    public var version: String
    public var build: Int
    public var bundleURL: URL
    public var bundleID: String

    public init(version: String, build: Int, bundleURL: URL, bundleID: String) {
        self.version = version
        self.build = build
        self.bundleURL = bundleURL
        self.bundleID = bundleID
    }

    public static func current(_ bundle: Bundle = .main) -> InstalledApp {
        let info = bundle.infoDictionary ?? [:]
        return InstalledApp(
            version: info["CFBundleShortVersionString"] as? String ?? "0",
            build: Int(info["CFBundleVersion"] as? String ?? "") ?? 0,
            bundleURL: bundle.bundleURL,
            bundleID: bundle.bundleIdentifier ?? ""
        )
    }

    /// 不能原地更新的原因；nil = 可以。
    /// - 直接从 .dmg 里打开、或者被系统「随机化」到临时位置运行（App Translocation）时，换掉的不是真正装好的那份。
    /// - 所在文件夹没有写权限（比如别的用户装进了「应用程序」）。
    public func cannotReplaceReason(fileManager: FileManager = .default) -> String? {
        let path = bundleURL.path
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            return "请先把 Songline 拖进「应用程序」再打开，然后才能自动更新。"
        }
        if !fileManager.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path) {
            return "没有权限替换 \(bundleURL.deletingLastPathComponent().path) 里的 Songline。可以重新运行安装命令来更新。"
        }
        return nil
    }
}

public enum UpdateFeed {
    /// 固定地址，不走 GitHub API（没有次数限制）。
    public static let url = URL(string: "https://github.com/mbmmhk/bilibili-audio-extractor/releases/download/mac-latest/latest.json")!

    /// 读取最新版本的说明。
    public static func fetch(from url: URL = UpdateFeed.url, session: URLSession = .shared) async throws -> UpdateInfo {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw UpdateError.message("检查更新失败（HTTP \(http.statusCode)）")
        }
        return try JSONDecoder().decode(UpdateInfo.self, from: data)
    }
}

public enum UpdateError: LocalizedError, Equatable {
    case message(String)
    public var errorDescription: String? {
        switch self { case let .message(text): text }
    }
}
