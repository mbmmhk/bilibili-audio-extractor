import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI

/// 悬浮在内容区底部的播放条。
struct PlayerBar: View {
    var model: SonglineAppModel
    var player: PlayerModel
    var ui: UIState

    var body: some View {
        Group {
            if let track = player.current {
                // 三栏都是弹性宽度：窗口窄（比如开着播放队列）时一起收缩，不把窗口撑宽。
                HStack(spacing: 14) {
                    nowPlaying(track).frame(minWidth: 150, maxWidth: 270, alignment: .leading)
                    VStack(spacing: 4) {
                        TransportControls(player: player, size: .regular)
                        Scrubber(player: player, track: track)
                    }
                    .frame(minWidth: 220, maxWidth: 520)
                    .layoutPriority(1)
                    trailing.frame(minWidth: 120, maxWidth: 270, alignment: .trailing)
                }
                .padding(.horizontal, 14)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "music.note").foregroundStyle(Theme.accent)
                    Text("在歌单里双击一首歌开始播放").foregroundStyle(.secondary)
                    Text("·  空格 播放/暂停  ·  ⌘← ⌘→ 切歌").foregroundStyle(.tertiary)
                }
                .font(.system(size: 12.5))
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: player.current == nil ? 44 : Theme.playerBarHeight)
        .background(VisualEffect(material: .hudWindow, blending: .withinWindow).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
        .animation(Theme.Motion.panel, value: player.current == nil)
    }

    private func nowPlaying(_ track: Track) -> some View {
        HStack(spacing: 11) {
            Button { ui.showNowPlaying = true } label: {
                Artwork(url: track.coverURL, seed: track.jobID, size: 48, corner: 7)
                    .overlay { ExpandHint() }
            }
            .buttonStyle(.plain)
            .help("歌词（⌘L）")
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Text(player.isBetweenSongs ? "聊天中 · \(track.shortAlbumTitle)" :
                        [track.artist, track.shortAlbumTitle].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(player.isBetweenSongs ? Theme.accent : .secondary)
                    .lineLimit(1)
            }
            .animation(Theme.Motion.standard, value: track.id)
            FavoriteButton(model: model, track: track, ui: ui)
        }
    }

    private var trailing: some View {
        HStack(spacing: 4) {
            // 带字的开关：图标表达不清「跳过聊天」。
            Button {
                withAnimation(Theme.Motion.standard) { player.mode = player.mode == .songsOnly ? .wholeStream : .songsOnly }
                ui.show(toast: player.mode == .songsOnly ? "只听歌：一首唱完直接跳下一首" : "整场播放：歌与歌之间的聊天也播")
            } label: {
                Text("只听歌")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(player.mode == .songsOnly ? Theme.accent : .secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(player.mode == .songsOnly ? Theme.accentSoft : Color.primary.opacity(0.06)))
                    .overlay(Capsule().strokeBorder(player.mode == .songsOnly ? Theme.accent.opacity(0.4) : .clear))
                    .fixedSize()
            }
            .buttonStyle(PressScale())
            .padding(.trailing, 4)
            .help(player.mode == .songsOnly ? "已打开：一首唱完直接跳下一首，跳过聊天（⇧⌘S）" : "已关闭：歌与歌之间的聊天也会播（⇧⌘S）")

            Button { ui.showNowPlaying.toggle() } label: {
                Image(systemName: "quote.bubble").font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(active: ui.showNowPlaying))
            .help("歌词（⌘L）")

            Button { ui.showQueue.toggle() } label: {
                Image(systemName: "list.bullet").font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(active: ui.showQueue))
            .help("播放队列（⌘J）")

            // 地方不够时音量只留一个图标。
            ViewThatFits(in: .horizontal) {
                VolumeControl(player: player, showSlider: true).padding(.leading, 6)
                VolumeControl(player: player, showSlider: false)
            }
        }
    }
}

/// 上一首 / 播放暂停 / 下一首。
struct TransportControls: View {
    enum Size { case regular, large }
    var player: PlayerModel
    var size: Size

    var body: some View {
        let big = size == .large
        HStack(spacing: big ? 34 : 20) {
            Button(action: player.previous) {
                Image(systemName: "backward.fill").font(.system(size: big ? 22 : 14))
            }
            .buttonStyle(IconButtonStyle(size: big ? 44 : 30))
            .help("上一首（⌘←）")

            Button(action: player.togglePlay) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: big ? 26 : 15, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: player.isPlaying ? 0 : (big ? 2 : 1))
                    .frame(width: big ? 64 : 36, height: big ? 64 : 36)
                    .background(Circle().fill(Theme.accent))
                    .shadow(color: Theme.accent.opacity(0.4), radius: big ? 14 : 6, y: 3)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PressScale())
            .help(player.isPlaying ? "暂停（空格）" : "播放（空格）")

            Button(action: player.next) {
                Image(systemName: "forward.fill").font(.system(size: big ? 22 : 14))
            }
            .buttonStyle(IconButtonStyle(size: big ? 44 : 30))
            .disabled(!player.queue.hasNext)
            .help("下一首（⌘→）")
        }
    }
}

/// 当前这首歌的进度条：悬停变粗并显示时间，拖动跳转。
struct Scrubber: View {
    var player: PlayerModel
    var track: Track
    var tint: Color = Theme.accent
    @State private var hoverX: CGFloat?
    @State private var dragFraction: Double?

    var body: some View {
        HStack(spacing: 10) {
            Text(formatTime(shownElapsed))
                .frame(width: 40, alignment: .trailing)
                .contentTransition(.numericText())
            GeometryReader { geo in
                let width = geo.size.width
                let active = hoverX != nil || dragFraction != nil
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12)).frame(height: active ? 6 : 4)
                    Capsule().fill(tint).frame(width: max(0, width * fraction), height: active ? 6 : 4)
                    Circle().fill(.white)
                        .frame(width: 12, height: 12)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .offset(x: width * fraction - 6)
                        .opacity(active ? 1 : 0)
                    if let hoverX, dragFraction == nil {
                        Text(formatTime(track.duration * Double(hoverX / width)))
                            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.regularMaterial, in: Capsule())
                            .fixedSize()
                            .offset(x: min(max(0, hoverX - 18), width - 40), y: -16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 14)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case let .active(p) = phase { hoverX = p.x } else { hoverX = nil }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { dragFraction = min(max(0, Double($0.location.x / width)), 1) }
                        .onEnded { _ in
                            if let f = dragFraction { player.seek(toFraction: f) }
                            dragFraction = nil
                        }
                )
                .animation(Theme.Motion.hover, value: active)
            }
            .frame(height: 16)
            Text(formatTime(track.duration)).frame(width: 40, alignment: .leading)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    private var fraction: Double {
        if let dragFraction { return dragFraction }
        guard track.duration > 0 else { return 0 }
        return min(player.elapsed / track.duration, 1)
    }

    private var shownElapsed: Double { dragFraction.map { $0 * track.duration } ?? player.elapsed }
}

struct FavoriteButton: View {
    var model: SonglineAppModel
    var track: Track
    var ui: UIState
    var size: CGFloat = 28

    var body: some View {
        let on = model.store.isFavorite(track)
        Button {
            withAnimation(Theme.Motion.standard) {
                if model.store.toggleFavorite(track) {
                    ui.show(toast: model.store.isFavorite(track) ? "已加入我喜欢的歌" : "已取消收藏")
                }
            }
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(on ? Theme.accent : .secondary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: on)
        }
        .buttonStyle(IconButtonStyle(size: size))
        .disabled(track.bvid == nil)
        .help(on ? "取消收藏（⌘D）" : "收藏（⌘D）")
    }
}

private struct VolumeControl: View {
    @Bindable var player: PlayerModel
    var showSlider: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button {
                player.volume = player.volume > 0 ? 0 : 1
            } label: {
                Image(systemName: player.volume == 0 ? "speaker.slash.fill" : (player.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"))
                    .font(.system(size: 11))
                    .frame(width: 16)
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help("静音")
            if showSlider {
                Slider(value: $player.volume, in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 74)
            }
        }
    }
}

/// 按下时缩小一点。
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(Theme.Motion.hover, value: configuration.isPressed)
    }
}

/// 封面上悬停时出现的「展开歌词」箭头。
private struct ExpandHint: View {
    @State private var hovering = false

    var body: some View {
        Image(systemName: "chevron.up")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
            .opacity(hovering ? 1 : 0)
            .contentShape(Rectangle())
            .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
    }
}
