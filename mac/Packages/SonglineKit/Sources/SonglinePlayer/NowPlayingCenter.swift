import AppKit
import MediaPlayer
import SonglineCore

/// 接入系统：键盘媒体键、耳机按键、控制中心和锁屏的「正在播放」。
/// 显示的进度是「这首歌」的，不是整场回放的。
@MainActor
final class NowPlayingCenter {
    private weak var player: PlayerModel?
    private var artworkTask: Task<Void, Never>?
    private var artwork: MPMediaItemArtwork?

    init(player: PlayerModel) {
        self.player = player
        Self.registerCommands(for: self)
    }

    // 系统会在它自己的后台线程上调用下面这些回调（媒体键、取封面）。
    // 回调如果在 @MainActor 的方法里创建，Swift 6 会把它当成「只能在主线程运行」，
    // 系统在别的线程调用时运行时检查直接让 App 崩溃。所以都放在 nonisolated 的地方创建，
    // 需要碰播放器时再切回主线程。

    private nonisolated static func registerCommands(for center: NowPlayingCenter) {
        let commands = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (PlayerModel) -> Void) {
            command.addTarget { [weak center] _ in
                guard let center else { return .commandFailed }
                Task { @MainActor in if let player = center.player { action(player) } }
                return .success
            }
        }
        on(commands.playCommand) { $0.resume() }
        on(commands.pauseCommand) { $0.pause() }
        on(commands.togglePlayPauseCommand) { $0.togglePlay() }
        on(commands.nextTrackCommand) { $0.next() }
        on(commands.previousTrackCommand) { $0.previous() }
        commands.changePlaybackPositionCommand.addTarget { [weak center] event in
            guard let center, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in
                if let p = center.player, let d = p.current?.duration, d > 0 { p.seek(toFraction: position / d) }
            }
            return .success
        }
    }

    /// 系统要封面时直接返回已经加载好的图，不碰主线程。
    nonisolated static func makeArtwork(_ box: ImageBox) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: box.image.size) { @Sendable _ in box.image }
    }

    /// 换歌了：更新歌名并重新加载封面。
    func trackChanged() {
        artwork = nil
        artworkTask?.cancel()
        update()
        guard let url = player?.current?.coverURL else { return }
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data), !Task.isCancelled else { return }
            self?.artwork = Self.makeArtwork(ImageBox(image: image))
            self?.update()
        }
    }

    /// 播放状态或进度变了。
    func update() {
        let center = MPNowPlayingInfoCenter.default()
        guard let player, let track = player.current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = player.isPlaying ? .playing : .paused
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = player.queue.hasNext
    }
}

/// 封面图交给系统时要跨线程。图片加载完就不再改动，所以可以安全共享。
/// （新版 SDK 里 NSImage 已经是 Sendable，旧版还不是，用这个包装两边都能编译。）
final class ImageBox: @unchecked Sendable {
    let image: NSImage
    init(image: NSImage) { self.image = image }
}
