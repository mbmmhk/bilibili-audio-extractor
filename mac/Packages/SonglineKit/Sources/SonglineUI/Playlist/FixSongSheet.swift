import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI

/// 修正一首歌：选候选歌名或自己填，调整起止时间，或者把这一段从歌单里去掉。
struct FixSongSheet: View {
    var job: Job
    var index: Int
    var library: LibraryModel
    var player: PlayerModel
    var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var artist: String
    @State private var startText: String
    @State private var endText: String
    @State private var busy = false
    @State private var error: String?
    @State private var confirmingRemove = false

    private let entry: TimelineEntry
    private let track: Track

    init(job: Job, index: Int, library: LibraryModel, player: PlayerModel, ui: UIState) {
        self.job = job
        self.index = index
        self.library = library
        self.player = player
        self.ui = ui
        let entry = job.timeline[index]
        self.entry = entry
        self.track = job.tracks[index]
        _title = State(initialValue: entry.song?.title ?? "")
        _artist = State(initialValue: entry.song?.artist ?? "")
        _startText = State(initialValue: formatTime(entry.start))
        _endText = State(initialValue: formatTime(entry.end))
    }

    /// 正在播的就是这场回放：可以一键把开始 / 结束设成当前位置。
    private var listeningHere: Bool { player.current?.jobID == job.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("修正这首歌").font(.system(size: 20, weight: .bold))
                Text("改过的歌会标成「已校对」，不再提示待确认。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }

            if entry.voiceSuspect { voiceNotice }

            if !candidates.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("可能是").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    FlowRow(candidates) { song in
                        Button {
                            title = song.title
                            artist = song.artist
                        } label: {
                            Text(song.artist.isEmpty ? song.title : "\(song.title) · \(song.artist)")
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: Theme.buttonCorner, style: .continuous)
                                    .fill(title == song.title ? Theme.selection : Theme.hover))
                                .overlay(RoundedRectangle(cornerRadius: Theme.buttonCorner, style: .continuous)
                                    .strokeBorder(title == song.title ? Color.primary.opacity(0.3) : .clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("歌名").foregroundStyle(.secondary)
                    TextField("歌名", text: $title).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("原唱").foregroundStyle(.secondary)
                    TextField("原唱（可以不填）", text: $artist).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("开始").foregroundStyle(.secondary)
                    timeField($startText)
                }
                GridRow {
                    Text("结束").foregroundStyle(.secondary)
                    timeField($endText)
                }
            }
            .font(.system(size: 13))

            if !listeningHere {
                Text("提示：一边播放这场回放一边修正，可以一键把开始、结束设成当前播放的位置。")
                    .font(.system(size: 11.5)).foregroundStyle(.tertiary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.red)
            }

            HStack {
                Button("不是歌，从歌单移除", role: .destructive) { confirmingRemove = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .font(.system(size: 12.5))
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button {
                    save()
                } label: {
                    if busy { ProgressView().controlSize(.small) } else { Text("保存") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(busy || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .confirmationDialog("把「\(entry.title)」从歌单里移除？", isPresented: $confirmingRemove) {
            Button("移除", role: .destructive) { remove() }
        } message: {
            Text("比如这段其实是背景音乐或聊天。重新识别这场回放会恢复识别结果。")
        }
    }

    /// 「可能是放的歌」：听一下，是主播唱的就确认（之后不再提示），不是就移除。
    private var voiceNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("这段听起来不像主播本人在唱", systemImage: "waveform.badge.exclamationmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.notice)
            Text("可能是背景音乐、放的原唱或别人的翻唱。听一下再决定：")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button {
                    player.play(job.tracks, startAt: index)
                } label: {
                    Label(isPlayingThis ? "正在播放" : "听一下", systemImage: isPlayingThis ? "speaker.wave.2.fill" : "play.fill")
                }
                .disabled(isPlayingThis)
                Button("是主播唱的") { save() }
                    .disabled(busy || title.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("不是，移除", role: .destructive) { confirmingRemove = true }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.notice.opacity(0.1)))
    }

    private var isPlayingThis: Bool { player.current?.id == track.id && player.isPlaying }

    /// 当前歌名 + 识别时的其他候选。
    private var candidates: [SongRef] {
        var list: [SongRef] = []
        for song in [entry.song].compactMap({ $0 }) + entry.alternatives where !list.contains(where: { $0.title == song.title }) {
            list.append(song)
        }
        return list.count > 1 ? list : []
    }

    private func timeField(_ text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            TextField("0:00", text: text).textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 110)
            if listeningHere {
                Button("用当前播放位置") { text.wrappedValue = formatTime(player.time) }
                    .buttonStyle(.link).font(.system(size: 12))
                Text(formatTime(player.time)).font(.system(size: 11.5)).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
    }

    private func save() {
        guard let start = parseTime(startText), let end = parseTime(endText) else {
            error = "时间格式不对，例如 3:25 或 1:02:03"
            return
        }
        let newTitle = title.trimmingCharacters(in: .whitespaces)
        let newArtist = artist.trimmingCharacters(in: .whitespaces)
        let changedName = newTitle != entry.song?.title || newArtist != (entry.song?.artist ?? "")
        let changedTime = abs(start - entry.start) >= 1 || abs(end - entry.end) >= 1
        run {
            try await library.correct(job, entryAt: index,
                                      title: changedName || !changedTime ? newTitle : nil,
                                      artist: changedName || !changedTime ? newArtist : nil,
                                      start: changedTime ? start : nil, end: changedTime ? end : nil)
            ui.show(toast: "已保存修正")
        }
    }

    private func remove() {
        run {
            try await library.removeEntry(job, at: index)
            ui.show(toast: "已从歌单移除")
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            do {
                try await action()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// 解析「3:25」「1:02:03」「205」这样的时间，单位秒。
func parseTime(_ text: String) -> Double? {
    let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Double($0) }
    guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
    return parts.reduce(0) { $0 * 60 + $1! }
}

/// 自动换行的一排小按钮。
struct FlowRow<Item, Content: View>: View {
    var items: [Item]
    var content: (Item) -> Content

    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in content(item) }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (indices: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = ([i], size.width, size.height)
            } else {
                current = (current.indices + [i], needed, max(current.height, size.height))
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
