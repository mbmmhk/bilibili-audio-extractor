import Foundation
import Testing
@testable import SonglineBackend

/// 在临时目录里搭一份假的后端源码。
func fakeBackend() throws -> BackendPaths {
    let root = FileManager.default.temporaryDirectory.appending(path: "songline-test-\(UUID().uuidString)")
    let source = root.appending(path: "backend")
    try FileManager.default.createDirectory(at: source.appending(path: "src/songline"), withIntermediateDirectories: true)
    try "[project]".write(to: source.appending(path: "pyproject.toml"), atomically: true, encoding: .utf8)
    try "lock".write(to: source.appending(path: "uv.lock"), atomically: true, encoding: .utf8)
    try "print(1)".write(to: source.appending(path: "src/songline/cli.py"), atomically: true, encoding: .utf8)
    return BackendPaths(source: source, bundledUV: nil, support: root.appending(path: "support"))
}

@Test func fingerprintChangesWithTheCode() throws {
    let paths = try fakeBackend()
    let before = try paths.sourceFingerprint()
    #expect(try paths.sourceFingerprint() == before)  // 稳定
    try "print(2)".write(to: paths.source.appending(path: "src/songline/cli.py"), atomically: true, encoding: .utf8)
    #expect(try paths.sourceFingerprint() != before)
}

@Test func notInstalledUntilVenvAndStampMatch() throws {
    let paths = try fakeBackend()
    #expect(!paths.isInstalled())
    let bin = paths.songline
    try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh".write(to: bin, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
    try "stale".write(to: paths.installStamp, atomically: true, encoding: .utf8)
    #expect(!paths.isInstalled())
    try paths.sourceFingerprint().write(to: paths.installStamp, atomically: true, encoding: .utf8)
    #expect(paths.isInstalled())
}

@Test func parsesModelProgressLines() {
    #expect(ModelProgress(line: #"{"done": 800000000, "total": 1600000000}"#)?.fraction == 0.5)
    #expect(ModelProgress(line: #"{"done": 5, "total": 0}"#)?.fraction == nil)
    #expect(ModelProgress(line: "Fetching 4 files") == nil)
    #expect(ModelProgress(line: #"{"done": 430000000, "total": 1600000000}"#)?.description.contains("0.43 / 1.60 GB") == true)
}

@Test func subprocessReportsLinesAndFailures() async throws {
    let lines = LockedLines()
    try await Subprocess(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo one; echo two"])
        .run(log: nil) { lines.append($0) }
    #expect(lines.all == ["one", "two"])
    await #expect(throws: Subprocess.Failed.self) {
        try await Subprocess(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo boom; exit 3"]).run(log: nil)
    }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ s: String) { lock.lock(); lines.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}

@Test func detectsTakenPortsAndFindsAFreeOne() throws {
    let free = try #require(BackendRuntime.freePort())
    #expect(BackendRuntime.isPortFree(free))
    // 占住这个端口，再检查一次。
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = in_port_t(UInt16(free).bigEndian)
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    #expect(bound == 0)
    #expect(!BackendRuntime.isPortFree(free))
}

@Test func orphanCleanupOnlyTouchesSonglineServers() throws {
    let paths = try fakeBackend()
    try FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
    // 一个和 Songline 无关的进程（这次测试自己）：不能被关掉，记录文件要清掉。
    try String(ProcessInfo.processInfo.processIdentifier).write(to: paths.serverPID, atomically: true, encoding: .utf8)
    BackendRuntime.stopOrphanedServer(pidFile: paths.serverPID)
    #expect(!FileManager.default.fileExists(atPath: paths.serverPID.path))
    let me = try #require(BackendRuntime.processInfo(ProcessInfo.processInfo.processIdentifier))
    #expect(me.ppid != 1 && !me.command.isEmpty)
}
