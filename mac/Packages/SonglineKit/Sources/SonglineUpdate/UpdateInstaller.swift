import CryptoKit
import Foundation

/// 下载新版本，换掉正在用的 App，然后重新打开。
///
/// 1. 下载 .dmg，核对 SHA-256。
/// 2. 挂载，确认里面的 Songline.app 是同一个 App（bundle id）、版本号和说明一致、签名完好。
/// 3. 复制到正在用的 App 旁边（`Songline.app.new`，同一个磁盘，换起来是瞬间的事）。
/// 4. `relaunch`：交给一个小脚本——等 App 退出，把新的换上去（失败就恢复旧的），再打开。
public struct UpdateInstaller: Sendable {
    public var app: InstalledApp

    public init(app: InstalledApp) {
        self.app = app
    }

    /// 新版本先放在这里，`relaunch` 时换上去。
    public var stagedURL: URL { app.bundleURL.deletingLastPathComponent().appending(path: "Songline.app.new") }

    /// 下载并准备好新版本。`progress` 是 0...1，在后台线程调用。
    public func prepare(_ update: UpdateInfo, progress: @escaping @Sendable (Double) -> Void) async throws {
        if let reason = app.cannotReplaceReason() { throw UpdateError.message(reason) }
        let work = FileManager.default.temporaryDirectory.appending(path: "songline-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let dmg = work.appending(path: "Songline.dmg")
        try await Downloader().download(update.url, to: dmg, progress: progress)
        guard try Self.sha256(of: dmg) == update.sha256.lowercased() else {
            throw UpdateError.message("下载的安装包校验不对（可能没下完整），请稍后再试。")
        }

        let mount = work.appending(path: "mnt")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try Self.run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        defer { try? Self.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path]) }

        let newApp = mount.appending(path: "Songline.app")
        try Self.check(newApp, matches: update, bundleID: app.bundleID)
        try? FileManager.default.removeItem(at: stagedURL)
        try Self.run("/usr/bin/ditto", [newApp.path, stagedURL.path])
    }

    /// 启动换新脚本。调用后应当马上退出 App（脚本会等 App 退出才动手）。
    public func relaunch(pid: Int32 = ProcessInfo.processInfo.processIdentifier) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Self.swapScript, "songline-update", String(pid), app.bundleURL.path, stagedURL.path]
        try process.run()
    }

    /// 参数：$1 App 的进程号，$2 正在用的 App，$3 新的 App，$4 用什么打开（测试时换掉，默认 open）。
    /// 先把旧的挪开、新的挪进来，成功了才删旧的；挪不进来就把旧的放回去，至少还能用。
    static let swapScript = """
    pid="$1"; app="$2"; new="$3"; opener="${4:-/usr/bin/open}"; old="$app.old"
    for _ in $(seq 1 300); do /bin/kill -0 "$pid" 2>/dev/null || break; /bin/sleep 0.2; done
    /bin/rm -rf "$old"
    if /bin/mv "$app" "$old"; then
      if /bin/mv "$new" "$app"; then /bin/rm -rf "$old"; else /bin/mv "$old" "$app"; fi
    fi
    "$opener" "$app"
    """

    // MARK: - 核对

    static func check(_ newApp: URL, matches update: UpdateInfo, bundleID: String) throws {
        guard let info = NSDictionary(contentsOf: newApp.appending(path: "Contents/Info.plist")) as? [String: Any] else {
            throw UpdateError.message("安装包里没有 Songline.app。")
        }
        guard info["CFBundleIdentifier"] as? String == bundleID else {
            throw UpdateError.message("安装包里的不是 Songline（bundle id 不一致），已停止更新。")
        }
        guard Int(info["CFBundleVersion"] as? String ?? "") == update.build else {
            throw UpdateError.message("安装包的版本号和更新说明对不上，请稍后再试。")
        }
        do {
            try run("/usr/bin/codesign", ["--verify", "--strict", newApp.path])
        } catch {
            throw UpdateError.message("安装包签名校验失败，已停止更新。")
        }
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.message("\((tool as NSString).lastPathComponent) 失败：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return output
    }
}

/// 带进度的下载。用 session 级的代理，进度回调最可靠。
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var progress: (@Sendable (Double) -> Void)?
    private var moveError: Error?

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        self.destination = destination
        self.progress = progress
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        if expected > 0 { progress?(Double(written) / Double(expected)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // 临时文件在这个回调返回后就会被删掉：必须现在挪走。
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            moveError = UpdateError.message("下载失败（HTTP \(http.statusCode)）")
            return
        }
        do {
            if let destination { try FileManager.default.moveItem(at: location, to: destination) }
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result = error ?? moveError
        let continuation = self.continuation
        self.continuation = nil
        if let result { continuation?.resume(throwing: result) } else { continuation?.resume() }
    }
}
