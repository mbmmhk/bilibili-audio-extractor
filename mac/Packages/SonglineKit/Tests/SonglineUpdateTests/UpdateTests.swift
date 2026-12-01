import Foundation
import Testing
@testable import SonglineUpdate

/// CI 发布的 latest.json（见 .github/workflows/ci.yml 的 publish-mac）。
let feedJSON = """
{"version":"0.1.0-dev.25","build":25,
 "url":"https://github.com/mbmmhk/bilibili-audio-extractor/releases/download/mac-latest/Songline.dmg",
 "sha256":"ABC123","notes":"Add auto update"}
"""

@Test func decodesTheFeedAndComparesByBuildNumber() throws {
    let info = try JSONDecoder().decode(UpdateInfo.self, from: Data(feedJSON.utf8))
    #expect(info.version == "0.1.0-dev.25" && info.build == 25 && info.notes == "Add auto update")
    #expect(info.isNewer(than: 24))
    #expect(!info.isNewer(than: 25))
    #expect(!info.isNewer(than: 30))
}

@Test func refusesToReplaceAnAppThatIsNotReallyInstalled() throws {
    func app(_ path: String) -> InstalledApp {
        InstalledApp(version: "1", build: 1, bundleURL: URL(filePath: path), bundleID: "app.songline.mac")
    }
    #expect(app("/Volumes/Songline 0.1.0/Songline.app").cannotReplaceReason() != nil)
    #expect(app("/private/var/folders/x/AppTranslocation/ABC/d/Songline.app").cannotReplaceReason() != nil)
    #expect(app("/System/Applications/Songline.app").cannotReplaceReason() != nil)  // 没有写权限

    let dir = try temporaryDirectory()
    #expect(app(dir.appending(path: "Songline.app").path).cannotReplaceReason() == nil)
}

@Test func checksTheDownloadedAppBeforeUsingIt() throws {
    let dir = try temporaryDirectory()
    let update = UpdateInfo(version: "0.1.0-dev.25", build: 25, url: URL(string: "https://example.com/x.dmg")!, sha256: "")

    let other = try fakeApp(in: dir, name: "Other.app", bundleID: "com.example.other", build: 25)
    #expect(throws: UpdateError.self) { try UpdateInstaller.check(other, matches: update, bundleID: "app.songline.mac") }

    let older = try fakeApp(in: dir, name: "Older.app", bundleID: "app.songline.mac", build: 24)
    #expect(throws: UpdateError.self) { try UpdateInstaller.check(older, matches: update, bundleID: "app.songline.mac") }

    let good = try fakeApp(in: dir, name: "Songline.app", bundleID: "app.songline.mac", build: 25)
    try UpdateInstaller.check(good, matches: update, bundleID: "app.songline.mac")

    // 签名之后又被改过：拒绝。
    try Data("tampered".utf8).write(to: good.appending(path: "Contents/MacOS/Songline"))
    #expect(throws: UpdateError.self) { try UpdateInstaller.check(good, matches: update, bundleID: "app.songline.mac") }
}

@Test func swapScriptReplacesTheAppAfterItQuits() throws {
    let dir = try temporaryDirectory()
    let app = dir.appending(path: "Songline.app")
    let new = dir.appending(path: "Songline.app.new")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: app.appending(path: "marker"))
    try Data("new".utf8).write(to: new.appending(path: "marker"))
    let opened = dir.appending(path: "opened")

    // 一个已经退出的进程号：脚本不用等。
    let exited = Process()
    exited.executableURL = URL(filePath: "/usr/bin/true")
    try exited.run()
    exited.waitUntilExit()

    // 「打开」换成记下打开了什么。
    let opener = dir.appending(path: "opener.sh")
    try "#!/bin/sh\necho \"$1\" > '\(opened.path)'\n".write(to: opener, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)

    let swap = Process()
    swap.executableURL = URL(filePath: "/bin/sh")
    swap.arguments = ["-c", UpdateInstaller.swapScript, "test", String(exited.processIdentifier), app.path, new.path, opener.path]
    try swap.run()
    swap.waitUntilExit()

    #expect(try String(contentsOf: app.appending(path: "marker"), encoding: .utf8) == "new")
    #expect(!FileManager.default.fileExists(atPath: new.path))
    #expect(!FileManager.default.fileExists(atPath: app.path + ".old"))
    #expect(try String(contentsOf: opened, encoding: .utf8).trimmingCharacters(in: .newlines) == app.path)
}

@Test func swapScriptKeepsTheOldAppWhenTheNewOneIsMissing() throws {
    let dir = try temporaryDirectory()
    let app = dir.appending(path: "Songline.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: app.appending(path: "marker"))

    let swap = Process()
    swap.executableURL = URL(filePath: "/bin/sh")
    swap.arguments = ["-c", UpdateInstaller.swapScript, "test", "999999", app.path, dir.appending(path: "missing").path, "/usr/bin/true"]
    try swap.run()
    swap.waitUntilExit()

    #expect(try String(contentsOf: app.appending(path: "marker"), encoding: .utf8) == "old")
}

@Test func hashesFiles() throws {
    let file = try temporaryDirectory().appending(path: "x")
    try Data("abc".utf8).write(to: file)
    #expect(try UpdateInstaller.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
}

// MARK: - 工具

func temporaryDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "songline-update-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// 一个最小的、本机签过名的 .app。
func fakeApp(in dir: URL, name: String, bundleID: String, build: Int) throws -> URL {
    let app = dir.appending(path: name)
    let macOS = app.appending(path: "Contents/MacOS")
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    let plist: [String: Any] = [
        "CFBundleIdentifier": bundleID, "CFBundleVersion": String(build), "CFBundleShortVersionString": "0.1.0",
        "CFBundleExecutable": "Songline", "CFBundlePackageType": "APPL",
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: app.appending(path: "Contents/Info.plist"))
    try "#!/bin/sh\n".write(to: macOS.appending(path: "Songline"), atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macOS.appending(path: "Songline").path)
    try UpdateInstaller.run("/usr/bin/codesign", ["--sign", "-", "--force", app.path])
    return app
}

// MARK: - 从头到尾：下载 → 核对 → 挂载 → 复制 → 换新

@Test func installsADownloadedUpdateEndToEnd() async throws {
    let dir = try temporaryDirectory()

    // 「正在用的」旧版本，装在一个可写的文件夹里。
    let apps = dir.appending(path: "Applications")
    try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    let installed = try fakeApp(in: apps, name: "Songline.app", bundleID: "app.songline.mac", build: 24)

    // 新版本打成 .dmg，和 CI 发布的一样。
    let stage = dir.appending(path: "stage")
    try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    _ = try fakeApp(in: stage, name: "Songline.app", bundleID: "app.songline.mac", build: 25)
    let dmg = dir.appending(path: "Songline.dmg")
    try UpdateInstaller.run("/usr/bin/hdiutil", ["create", "-quiet", "-volname", "Songline", "-srcfolder", stage.path,
                                                 "-fs", "HFS+", "-format", "UDZO", dmg.path])
    let info = UpdateInfo(version: "0.1.0-dev.25", build: 25, url: dmg, sha256: try UpdateInstaller.sha256(of: dmg))

    let app = InstalledApp(version: "0.1.0-dev.24", build: 24, bundleURL: installed, bundleID: "app.songline.mac")
    let installer = UpdateInstaller(app: app)
    let progress = ProgressLog()
    try await installer.prepare(info) { progress.record($0) }

    let staged = apps.appending(path: "Songline.app.new")
    #expect(InstalledApp.current(Bundle(url: staged)!).build == 25)
    #expect(progress.last == 1)

    // 校验和不对：拒绝，不留下半成品。
    var wrong = info
    wrong.sha256 = String(repeating: "0", count: 64)
    await #expect(throws: UpdateError.self) { try await installer.prepare(wrong) { _ in } }

    // 换新（App 已经「退出」，打开换成什么也不做）。
    let swap = Process()
    swap.executableURL = URL(filePath: "/bin/sh")
    swap.arguments = ["-c", UpdateInstaller.swapScript, "test", "999999", installed.path, staged.path, "/usr/bin/true"]
    try swap.run()
    swap.waitUntilExit()
    #expect(InstalledApp.current(Bundle(url: installed)!).build == 25)
    #expect(try FileManager.default.contentsOfDirectory(atPath: apps.path) == ["Songline.app"])
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func record(_ value: Double) { lock.withLock { values.append(value) } }
    var last: Double? { lock.withLock { values.last } }
}
