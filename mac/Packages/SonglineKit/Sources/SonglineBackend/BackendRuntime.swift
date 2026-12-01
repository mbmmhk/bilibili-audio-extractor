import Foundation
import Observation
import os

/// 后端现在处于哪一步。界面完全根据它决定显示什么。
public enum BackendState: Sendable, Equatable {
    case idle
    /// 首次安装中。`progress` 为 nil 表示无法估计进度。
    case installing(step: String, progress: Double?)
    case starting
    case running(URL)
    /// `detail` 是给开发者看的输出尾部，完整内容在日志文件里。
    case failed(message: String, detail: String)
}

/// 管理 Python 后端：首次安装、启动 `songline serve`、意外退出时重启、App 退出时关闭。
@MainActor @Observable
public final class BackendRuntime {
    public private(set) var state: BackendState = .idle
    public let paths: BackendPaths
    /// 通常是 8765（浏览器书签「发送到 Songline」用的就是它）；被别的程序占了时会换一个空闲端口。
    public private(set) var port: Int
    public let preferredPort: Int

    public var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    @ObservationIgnored private var server: Process?
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var restarts = 0
    @ObservationIgnored private let logger = Logger(subsystem: "app.songline", category: "backend")

    /// 后端意外退出后最多自动重启几次。
    static let maxRestarts = 3

    public init(paths: BackendPaths = .standard(), port: Int = 8765) {
        self.paths = paths
        self.port = port
        self.preferredPort = port
    }

    /// 准备好后端并启动。可以重复调用（比如出错后点「重试」）。
    public func start() async {
        if case .running = state { return }
        stopping = false
        state = .starting

        // 已经有一个 Songline 在跑（比如命令行版），直接用它。
        port = preferredPort
        if await isHealthy() {
            logger.info("attaching to the backend already running on \(self.port)")
            state = .running(baseURL)
            return
        }
        Self.stopOrphanedServer(pidFile: paths.serverPID)
        do {
            try FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
            try await installIfNeeded()
            try await downloadModelIfNeeded()
            state = .starting
            if !Self.isPortFree(port), let free = Self.freePort() {
                // 端口被别的程序占了（不是 Songline），换一个空闲的，别因此启动不了。
                logger.warning("port \(self.port) is taken by another program, using \(free)")
                port = free
            }
            try launchServer()
            try await waitUntilHealthy(timeout: 90)
            restarts = 0
            state = .running(baseURL)
        } catch {
            logger.error("backend failed: \(error.localizedDescription)")
            stopServer()
            state = .failed(message: Self.friendly(error), detail: error.localizedDescription)
        }
    }

    /// App 退出时调用：先礼貌地请后端退出，3 秒后还没退出就强制结束。
    public func stop() {
        stopping = true
        stopServer()
    }

    // MARK: - 安装

    private func installIfNeeded() async throws {
        guard !paths.isInstalled() else { return }
        guard let uv = paths.findUV() else { throw BackendError.uvMissing }
        guard FileManager.default.fileExists(atPath: paths.source.appending(path: "pyproject.toml").path) else {
            throw BackendError.sourceMissing(paths.source.path)
        }
        state = .installing(step: "安装 Python 和依赖（首次需要几分钟）", progress: nil)
        let fingerprint = try paths.sourceFingerprint()
        try await Subprocess(
            executable: uv,
            arguments: ["sync", "--locked", "--no-dev", "--no-editable", "--quiet"],
            directory: paths.source,
            environment: ["UV_PROJECT_ENVIRONMENT": paths.venv.path]
        ).run(log: openLog())
        try fingerprint.write(to: paths.installStamp, atomically: true, encoding: .utf8)
    }

    private func downloadModelIfNeeded() async throws {
        // 模型已经下好时，这条命令立刻结束、什么也不输出。
        try await Subprocess(executable: paths.songline, arguments: ["setup", "--json-progress"])
            .run(log: openLog()) { [weak self] line in
                guard let p = ModelProgress(line: line) else { return }
                Task { @MainActor in
                    self?.state = .installing(step: p.description, progress: p.fraction)
                }
            }
    }

    // MARK: - 运行

    private func launchServer() throws {
        let process = Process()
        process.executableURL = paths.songline
        process.arguments = ["serve", "--no-open", "--port", String(port)]
        let log = openLog()
        process.standardOutput = log
        process.standardError = log
        // 进程退出的回调在后台线程上：不能写成只能在主线程运行的闭包。
        process.terminationHandler = { @Sendable [weak self] p in
            let status = p.terminationStatus
            Task { @MainActor in self?.serverExited(status: status) }
        }
        try process.run()
        server = process
        try? String(process.processIdentifier).write(to: paths.serverPID, atomically: true, encoding: .utf8)
    }

    private func serverExited(status: Int32) {
        server = nil
        guard !stopping else { return }
        logger.error("backend exited unexpectedly (status \(status))")
        guard restarts < Self.maxRestarts else {
            state = .failed(message: "识别服务反复意外退出", detail: "退出码 \(status)，详情见日志")
            return
        }
        restarts += 1
        state = .starting
        Task { await start() }
    }

    private func stopServer() {
        try? FileManager.default.removeItem(at: paths.serverPID)
        guard let process = server, process.isRunning else { return }
        process.terminate()  // SIGTERM
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning, Date() < deadline { usleep(50_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        server = nil
    }

    private func isHealthy() async -> Bool {
        var request = URLRequest(url: baseURL.appending(path: "api/jobs"))
        request.timeoutInterval = 1
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func waitUntilHealthy(timeout: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await isHealthy() { return }
            if let server, !server.isRunning { throw BackendError.serverExited }
            try await Task.sleep(for: .milliseconds(300))
        }
        throw BackendError.serverTimeout
    }

    private func openLog() -> FileHandle? {
        let fm = FileManager.default
        if !fm.fileExists(atPath: paths.log.path) { fm.createFile(atPath: paths.log.path, contents: nil) }
        let handle = try? FileHandle(forWritingTo: paths.log)
        _ = try? handle?.seekToEnd()
        return handle
    }

    static func friendly(_ error: Error) -> String {
        switch error {
        case let e as BackendError: e.errorDescription ?? "启动失败"
        case is Subprocess.Failed: "安装没有完成，多半是网络问题。可以点「重试」，已经下载的部分不会重新下载。"
        default: error.localizedDescription
        }
    }
}

enum BackendError: LocalizedError {
    case uvMissing
    case sourceMissing(String)
    case serverExited
    case serverTimeout

    var errorDescription: String? {
        switch self {
        case .uvMissing: "找不到 uv（Python 环境管理工具）。App 里本应自带；开发时请先安装 uv。"
        case let .sourceMissing(path): "App 里缺少后端代码：\(path)"
        case .serverExited: "识别服务启动后马上退出了"
        case .serverTimeout: "识别服务启动超时"
        }
    }
}

/// `songline setup --json-progress` 输出的一行：{"done": 字节, "total": 字节}
struct ModelProgress: Equatable {
    var done: Int
    var total: Int

    init?(line: String) {
        struct Raw: Decodable { var done: Int; var total: Int }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(line.utf8)) else { return nil }
        done = raw.done
        total = raw.total
    }

    var fraction: Double? { total > 0 ? min(1, Double(done) / Double(total)) : nil }

    var description: String {
        let gb = { (b: Int) in String(format: "%.2f", Double(b) / 1e9) }
        let size = total > 0 ? "\(gb(done)) / \(gb(total)) GB" : "\(gb(done)) GB"
        return "下载语音识别模型 \(size)（只需一次）"
    }
}

// MARK: - 端口

extension BackendRuntime {
    /// 本机这个端口现在能不能用（试着绑定一下）。
    nonisolated static func isPortFree(_ port: Int) -> Bool {
        withSocket { fd in bind(fd, port: port) }
    }

    /// 让系统分配一个空闲端口。
    nonisolated static func freePort() -> Int? {
        var result: Int?
        _ = withSocket { fd in
            guard bind(fd, port: 0) else { return false }
            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) == 0 }
            }
            if ok { result = Int(UInt16(bigEndian: addr.sin_port)) }
            return ok
        }
        return result
    }

    private nonisolated static func withSocket(_ body: (Int32) -> Bool) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return body(fd)
    }

    private nonisolated static func bind(_ fd: Int32, port: Int) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}

// MARK: - 上次崩溃留下的识别服务

extension BackendRuntime {
    /// App 崩溃时来不及关掉识别服务，它会一直留在后台。启动时检查上次记下的进程：
    /// 还在运行、确实是 `songline serve`、而且已经没有父进程（被系统收养，父进程号是 1），就把它关掉。
    nonisolated static func stopOrphanedServer(pidFile: URL) {
        defer { try? FileManager.default.removeItem(at: pidFile) }
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1,
              let (ppid, command) = processInfo(pid), ppid == 1, command.contains("songline serve")
        else { return }
        kill(pid, SIGTERM)
    }

    /// 某个进程的父进程号和命令行（用 ps 查，查不到返回 nil）。
    nonisolated static func processInfo(_ pid: Int32) -> (ppid: Int32, command: String)? {
        let ps = Process()
        ps.executableURL = URL(filePath: "/bin/ps")
        ps.arguments = ["-o", "ppid=,command=", "-p", String(pid)]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return nil }
        ps.waitUntilExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard ps.terminationStatus == 0, let space = out.firstIndex(of: " "),
              let ppid = Int32(out[..<space]) else { return nil }
        return (ppid, String(out[space...]).trimmingCharacters(in: .whitespaces))
    }
}
