import AppKit
import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI

/// 一首歌在列表里要显示的东西。
struct TrackItem: Identifiable {
    var track: Track
    /// 识别可信度（0...1）；来自收藏等没有这个信息时为 nil。
    var confidence: Double? = nil
    var alternatives: [SongRef] = []
    /// 用户亲手校对过。
    var edited = false
    /// 听起来不像主播本人在唱（见 TimelineEntry.voiceSuspect）。
    var voiceSuspect = false
    /// 原识别记录被删掉、现在播不了。
    var unavailable = false
    /// 第三列显示的文字（出现于 / 收藏于 / 播放于）。生成这一行时就算好：
    /// 列表随时可能变化（取消收藏、识别校正），不能事后拿行号回头去查。
    var time = ""

    var id: String { track.id }
}

/// 歌曲列表：歌单页、搜索、我喜欢的歌、最近播放都用它。
struct TrackTable: View {
    var items: [TrackItem]
    var model: SonglineAppModel
    var player: PlayerModel
    var ui: UIState
    /// 显示「歌单」一列（搜索、收藏这种跨歌单的列表）。
    var showAlbum = false
    /// 第三列的标题和内容：歌单页是「出现于」，最近播放是「播放时间」等。
    var timeColumn = "出现于"
    var highlight = ""
    /// 打开「修正这首歌」。只有歌单页（识别完的）提供。
    var onFix: ((TrackItem) -> Void)? = nil
    @State private var selection: Int?

    private var playable: [Track] { items.filter { !$0.unavailable }.map(\.track) }

    var body: some View {
        // 收藏、最近播放可能有几百首：滚动到哪里才画到哪里。
        LazyVStack(spacing: 0) {
            header
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                TrackRowView(
                    item: item, number: i + 1, showAlbum: showAlbum, time: item.time, highlight: highlight,
                    isCurrent: player.current?.id == item.track.id, isPlaying: player.isPlaying,
                    isSelected: selection == i, isFavorite: model.store.isFavorite(item.track),
                    // 点正在播放的那首：暂停 / 继续，而不是从头再播。
                    play: { player.current?.id == item.track.id ? player.togglePlay() : play(i) },
                    select: { selection = i },
                    toggleFavorite: { toggleFavorite(item.track) },
                    fix: onFix.map { fix in { fix(item) } }
                )
                .contextMenu { menu(for: item, at: i) }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Theme.Motion.standard, value: items.map(\.id))
        .onAppear { ui.listKeyHandler = handleKey }
        .onDisappear { ui.listKeyHandler = nil }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("#").frame(width: 28, alignment: .center)
            Text("歌曲").frame(maxWidth: .infinity, alignment: .leading)
            if showAlbum { Text("歌单").frame(width: 200, alignment: .leading) }
            Text(timeColumn).frame(width: 84, alignment: .trailing)
            Color.clear.frame(width: 26)
            Text("时长").frame(width: 48, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.separator).frame(height: 1) }
        .padding(.bottom, 4)
    }

    private func play(_ index: Int) {
        guard items.indices.contains(index) else { return }
        guard !items[index].unavailable else {
            ui.show(toast: "原识别记录已删除，重新识别这场回放后就能播放")
            return
        }
        selection = index
        let before = items[..<index].filter { !$0.unavailable }.count
        player.play(playable, startAt: before)
    }

    private func toggleFavorite(_ track: Track) {
        withAnimation(Theme.Motion.standard) {
            if model.store.toggleFavorite(track) {
                ui.show(toast: model.store.isFavorite(track) ? "已加入我喜欢的歌" : "已取消收藏")
            }
        }
    }

    private func handleKey(_ key: UIState.ListKey) -> Bool {
        guard !items.isEmpty else { return false }
        switch key {
        case .up: selection = max(0, (selection ?? items.count) - 1)
        case .down: selection = min(items.count - 1, (selection ?? -1) + 1)
        case .enter:
            guard let selection, items.indices.contains(selection) else { return false }
            play(selection)
        }
        return true
    }

    @ViewBuilder private func menu(for item: TrackItem, at index: Int) -> some View {
        let track = item.track
        Button("播放") { play(index) }
        Button("下一首播放") { player.playNext([track]) }.disabled(item.unavailable)
        Button("加入播放队列") { player.addToQueue([track]) }.disabled(item.unavailable)
        Divider()
        Button(model.store.isFavorite(track) ? "取消收藏" : "收藏") { toggleFavorite(track) }
        Button("复制歌名") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(track.artist.isEmpty ? track.title : "\(track.title) - \(track.artist)", forType: .string)
            ui.show(toast: "已复制")
        }
        if let url = track.biliURL { Link("在 B 站打开到这一刻", destination: url) }
        if let onFix {
            Divider()
            Button("修正歌名和时间…") { onFix(item) }
        }
    }
}

extension Track {
    /// B 站视频里这首歌开始的那一刻。
    var biliURL: URL? {
        guard let bvid else { return nil }
        return URL(string: "https://www.bilibili.com/video/\(bvid)/?p=\(page)&t=\(Int(start))")
    }
}

private struct TrackRowView: View {
    var item: TrackItem
    var number: Int
    var showAlbum: Bool
    var time: String
    var highlight: String
    var isCurrent: Bool
    var isPlaying: Bool
    var isSelected: Bool
    var isFavorite: Bool
    var play: () -> Void
    var select: () -> Void
    var toggleFavorite: () -> Void
    /// 打开修正面板；nil 表示这里不能修正。
    var fix: (() -> Void)?
    @State private var hovering = false

    private var track: Track { item.track }

    var body: some View {
        HStack(spacing: 12) {
            leading.frame(width: 28)
            HStack(spacing: 10) {
                if showAlbum { Artwork(url: track.coverURL, seed: track.jobID, size: 36, corner: 5) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(highlighted(track.title, matching: highlight))
                            .font(.system(size: 13.5, weight: isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? Theme.accent : .primary)
                            .lineLimit(1)
                        if item.edited {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 11)).foregroundStyle(.green.opacity(0.8))
                                .help("已校对")
                        } else if item.voiceSuspect {
                            hint("可能是放的歌", color: Theme.notice,
                                 help: "听起来不像主播本人在唱，可能是背景音乐、放的原唱或别人的翻唱。")
                        } else if let c = item.confidence, c < 0.6, track.title != "未识别" {
                            hint("待确认", color: Theme.warning, help: alternativesHelp)
                        }
                    }
                    if !track.artist.isEmpty {
                        Text(highlighted(track.artist, matching: highlight))
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showAlbum {
                Text(track.shortAlbumTitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    .help(track.albumTitle)
                    .frame(width: 200, alignment: .leading)
            }
            Text(time).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 84, alignment: .trailing)
            Button(action: toggleFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isFavorite ? Theme.accent : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(IconButtonStyle(size: 26))
            .opacity(isFavorite || hovering ? 1 : 0)
            .help(isFavorite ? "取消收藏（⌘D 收藏正在播放的歌）" : "收藏")
            Text(formatTime(track.duration)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: Theme.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrent ? Theme.accentFaint : (isSelected ? Theme.hover.opacity(1.6) : (hovering ? Theme.hover : .clear)))
        )
        .opacity(item.unavailable ? 0.45 : 1)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
        .onTapGesture(count: 2, perform: play)
        .simultaneousGesture(TapGesture().onEnded(select))
    }

    @ViewBuilder private var leading: some View {
        if hovering && !item.unavailable {
            Button(action: play) {
                Image(systemName: isCurrent && isPlaying ? "pause.fill" : "play.fill").font(.system(size: 12))
            }
            .buttonStyle(IconButtonStyle(size: 26))
        } else if isCurrent {
            EqualizerBars(playing: isPlaying)
        } else {
            Text("\(number)").font(.system(size: 12)).foregroundStyle(.tertiary).monospacedDigit()
        }
    }

    /// 标签；能修正时点一下打开修正面板。
    @ViewBuilder
    private func hint(_ text: String, color: Color, help: String) -> some View {
        if let fix {
            Button(action: fix) { Badge(text: text, color: color) }
                .buttonStyle(.plain)
                .help(help + "\n点一下确认或修正")
        } else {
            Badge(text: text, color: color).help(help)
        }
    }

    private var alternativesHelp: String {
        let names = item.alternatives.map { $0.artist.isEmpty ? $0.title : "\($0.title) - \($0.artist)" }
        let confidence = item.confidence.map { "可信度 \(Int($0 * 100))%" } ?? ""
        return names.isEmpty ? "识别把握不大（\(confidence)）" : "\(confidence)。也可能是：\n" + names.joined(separator: "\n")
    }
}
