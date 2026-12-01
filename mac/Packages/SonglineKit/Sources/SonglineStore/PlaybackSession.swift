import Foundation
import os
import SonglineCore

/// 上次播放的现场：队列、播到第几首的第几秒、播放模式、音量。关掉 App 再打开时接着来。
/// 歌按「视频 + 第几 P + 开始时间」记（和收藏一样），重新识别过也能对上。
public struct PlaybackSession: Codable, Sendable, Equatable {
    public var queue: [SavedSong]
    public var position: Int?
    /// 当前这首已经播了多少秒。
    public var elapsed: Double
    public var mode: PlaybackMode
    public var volume: Float

    public init(queue: [SavedSong], position: Int?, elapsed: Double, mode: PlaybackMode, volume: Float) {
        self.queue = queue
        self.position = position
        self.elapsed = elapsed
        self.mode = mode
        self.volume = volume
    }

    /// 从播放队列生成。没有对应 B 站视频的歌（还在解析中）对不回来，不记。
    public init(tracks: [Track], position: Int?, elapsed: Double, mode: PlaybackMode, volume: Float) {
        let kept = tracks.enumerated().filter { $0.element.bvid != nil }
        self.queue = kept.map { SavedSong(track: $0.element) }
        self.position = position.flatMap { p in kept.firstIndex { $0.offset == p } }
        self.elapsed = elapsed
        self.mode = mode
        self.volume = volume
    }

    /// 存在 ~/Library/Application Support/Songline/session.json。
    public static func standardFile() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Songline/session.json")
    }

    public static func load(from file: URL?) -> PlaybackSession? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(PlaybackSession.self, from: data)
    }

    public func save(to file: URL?) {
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
        } catch {
            Logger(subsystem: "app.songline", category: "store").error("could not save session: \(error.localizedDescription)")
        }
    }
}
