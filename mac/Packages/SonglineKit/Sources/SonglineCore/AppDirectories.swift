import Foundation

/// App 自己的文件放在哪。
public enum AppDirectories {
    /// `~/Library/Application Support/Songline`：收藏、播放进度、Python 环境、日志。
    /// 设了环境变量 `SONGLINE_SUPPORT_DIR` 就用它（模拟一台全新的电脑来测试安装，不碰真实数据）。
    /// SonglineBackend 不依赖本模块，在 BackendPaths 里用同样的规则。
    public static var support: URL {
        if let dir = ProcessInfo.processInfo.environment["SONGLINE_SUPPORT_DIR"], !dir.isEmpty {
            return URL(filePath: dir, directoryHint: .isDirectory)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Songline", directoryHint: .isDirectory)
    }
}
