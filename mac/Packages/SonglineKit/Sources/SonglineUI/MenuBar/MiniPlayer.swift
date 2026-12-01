import AppKit
import SonglineState
import SwiftUI

/// 菜单栏迷你播放器：封面、歌名、播放控制、进度。App 本体用 `MenuBarExtra` 放它。
public struct MiniPlayer: View {
    var model: SonglineAppModel

    public init(model: SonglineAppModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 14) {
            if let player = model.player, let track = player.current {
                HStack(spacing: 12) {
                    Artwork(url: track.coverURL, seed: track.jobID, size: 56, corner: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        Text(track.artist.isEmpty ? track.albumTitle : track.artist)
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    FavoriteButton(model: model, track: track, ui: .shared)
                }
                Scrubber(player: player, track: track)
                TransportControls(player: player, size: .regular)
            } else {
                Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(Theme.accent)
                Text("没有在播放").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("打开 Songline") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 300)
        .tint(Theme.accent)
    }
}
