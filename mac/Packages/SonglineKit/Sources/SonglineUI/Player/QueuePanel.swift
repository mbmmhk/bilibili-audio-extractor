import SonglineCore
import SonglinePlayer
import SwiftUI

/// 播放队列：从右侧滑出。拖动调整顺序，悬停出现移除按钮，双击跳过去播放。
struct QueuePanel: View {
    var player: PlayerModel
    var ui: UIState

    private var upcomingStart: Int { (player.queue.position ?? -1) + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("播放队列").font(.system(size: 17, weight: .bold))
                Spacer()
                Button { ui.showQueue = false } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 26))
                    .help("关闭（Esc 或 ⌘J）")
            }
            .padding(.horizontal, 18)
            .padding(.top, 46)
            .padding(.bottom, 14)

            if let current = player.current {
                section("正在播放")
                QueueRow(track: current, isCurrent: true, isPlaying: player.isPlaying, remove: nil) {}
                    .padding(.horizontal, 10)
            }

            HStack {
                section("接下来 · \(player.queue.upcoming.count) 首")
                Spacer()
                if !player.queue.upcoming.isEmpty {
                    Button("清空") { withAnimation(Theme.Motion.standard) { player.clearUpcoming() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                        .padding(.trailing, 18)
                        .padding(.top, 14)
                }
            }

            if player.queue.upcoming.isEmpty {
                Text("队列是空的。在歌曲上右键选择「下一首播放」或「加入播放队列」。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(18)
                Spacer()
            } else {
                List {
                    ForEach(Array(player.queue.upcoming.enumerated()), id: \.element.id) { i, track in
                        QueueRow(track: track, isCurrent: false, isPlaying: false,
                                 remove: { withAnimation(Theme.Motion.standard) { _ = player.removeFromQueue(at: upcomingStart + i) } }) {
                            player.playQueueItem(at: upcomingStart + i)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowSeparator(.hidden)
                    }
                    .onMove { from, to in
                        guard let f = from.first else { return }
                        let target = to > f ? to - 1 : to
                        player.moveInQueue(from: upcomingStart + f, to: upcomingStart + target)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 4)
                .padding(.bottom, Theme.playerBarHeight + 20)
            }
        }
        .background(VisualEffect(material: .sidebar))
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 6)
    }
}

private struct QueueRow: View {
    var track: Track
    var isCurrent: Bool
    var isPlaying: Bool
    var remove: (() -> Void)?
    var play: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Artwork(url: track.coverURL, seed: track.jobID, size: 36, corner: 5)
                .overlay { if isCurrent { EqualizerBars(playing: isPlaying, color: .white).padding(6).background(.black.opacity(0.35)).clipShape(RoundedRectangle(cornerRadius: 5)) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isCurrent ? Theme.accent : .primary).lineLimit(1)
                Text([track.artist, track.shortAlbumTitle].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let remove, hovering {
                Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help("从队列移除")
            } else {
                Text(formatTime(track.duration)).font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Theme.hover : .clear))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
        .onTapGesture(count: 2, perform: play)
    }
}
