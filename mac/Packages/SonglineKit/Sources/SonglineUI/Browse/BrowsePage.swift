import AppKit
import SonglineCore
import SonglineState
import SwiftUI

/// 浏览一个 UP 主的合集 / 系列：按月份列出回放和识别状态，多选后批量识别。
struct BrowsePage: View {
    @Bindable var browse: BrowseModel
    var library: LibraryModel
    var ui: UIState
    @State private var starting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if browse.sources.count > 1 { sourcePicker }
                toolbar
                if let error = browse.error { errorBanner(error) }
                list
                footer
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 44)
            .padding(.bottom, Theme.playerBarHeight + (browse.selection.isEmpty ? 40 : 120))
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Theme.accent.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 260).ignoresSafeArea()
        }
        .overlay(alignment: .bottom) {
            if !browse.selection.isEmpty {
                selectionBar
                    .padding(.horizontal, 24)
                    .padding(.bottom, Theme.playerBarHeight + Theme.playerBarInset * 2)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.standard, value: browse.selection.isEmpty)
        .animation(Theme.Motion.standard, value: browse.onlyUnrecognized)
        .background {
            // Esc 取消选择。
            Button("") { browse.clearSelection() }.keyboardShortcut(.cancelAction).hidden()
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 18) {
            Artwork(url: browse.owner.faceURL, seed: String(browse.owner.mid), size: 72, corner: 36)
                .shadow(color: Theme.accent.opacity(0.3), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text("UP 主").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                Text(browse.owner.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
                Text(summary).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer()
            Link(destination: URL(string: "https://space.bilibili.com/\(browse.owner.mid)")!) {
                Label("在 B 站打开", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("在浏览器里打开 UP 主的主页")
        }
    }

    private var summary: String {
        var parts = ["\(browse.sources.count) 个合集 / 系列"]
        if browse.recognizedCount > 0 { parts.append("这里识别过 \(browse.recognizedCount) 场") }
        return parts.joined(separator: " · ")
    }

    /// 合集 / 系列切换。
    private var sourcePicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(browse.sources) { source in
                    let selected = source.key == browse.source?.key
                    Button {
                        Task { await browse.open(source) }
                    } label: {
                        HStack(spacing: 5) {
                            Text(source.kindName).foregroundStyle(selected ? Theme.accent : .secondary)
                            Text(source.title).lineLimit(1)
                            Text("\(source.total)").foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(selected ? Theme.accentSoft : Theme.hover))
                        .overlay(Capsule().strokeBorder(selected ? Theme.accent.opacity(0.35) : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.never)
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Text(browse.source == nil ? "" : "共 \(browse.total) 个视频，新的在前")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
            Spacer()
            Toggle("只看未识别", isOn: $browse.onlyUnrecognized)
                .toggleStyle(.checkbox).font(.system(size: 12.5))
            Button("选最近 5 场未识别") { browse.selectRecentUnrecognized(5) }
                .buttonStyle(SecondaryButtonStyle(tint: Theme.accent))
                .disabled(browse.videos.isEmpty)
                .help("点月份前的勾选框可以整月选；按住 Shift 点击可以连选")
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.system(size: 12.5)).lineLimit(2)
            Spacer()
            Button("重试") { Task { await browse.videos.isEmpty ? browse.open() : browse.loadMore() } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
    }

    // MARK: - 列表

    private var list: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(browse.groups) { group in
                VStack(spacing: 0) {
                    monthHeader(group)
                    ForEach(group.videos) { video in
                        BrowseRow(video: video, status: browse.status(of: video),
                                  selected: browse.selection.contains(video.bvid),
                                  toggle: { extend in browse.toggle(video, extend: extend) },
                                  open: { id in ui.go(.job(id), library: library) })
                            .onAppear { if video.bvid == browse.videos.last?.bvid { Task { await browse.loadMore() } } }
                        if video.bvid != group.videos.last?.bvid { Divider().padding(.leading, 52) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
            }
        }
    }

    private func monthHeader(_ group: BrowseModel.MonthGroup) -> some View {
        let done = group.videos.count { if case .done = browse.status(of: $0) { true } else { false } }
        let picked = group.videos.count { browse.selection.contains($0.bvid) }
        let anySelectable = group.videos.contains { browse.status(of: $0).selectable }
        return HStack(spacing: 12) {
            Checkbox(checked: browse.isMonthSelected(group)) { browse.toggleMonth(group) }
                .disabled(!anySelectable)
                .help("选中这个月所有没识别的")
            Text(group.title).font(.system(size: 13, weight: .bold))
            Text(["\(group.videos.count) 场", done > 0 ? "已识别 \(done)" : nil, picked > 0 ? "已选 \(picked)" : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(Theme.hover.opacity(0.6))
    }

    @ViewBuilder private var footer: some View {
        HStack {
            Spacer()
            if browse.loading {
                ProgressView().controlSize(.small)
            } else if browse.videos.isEmpty, browse.error == nil {
                Text("这里还没有视频").foregroundStyle(.secondary)
            } else if !browse.hasMore, !browse.videos.isEmpty {
                Text(browse.onlyUnrecognized && browse.shownVideos.isEmpty ? "这里的回放都识别过了" : "已经到底了")
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .font(.system(size: 12))
        .frame(height: 32)
    }

    // MARK: - 底部浮条

    private var selectionBar: some View {
        let count = browse.selectedVideos.count
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("已选 \(count) 场 · 共 \(hours(browse.selectedSeconds))").font(.system(size: 14, weight: .bold))
                Text("预计约 \(minutesText(browse.estimatedMinutes)) · 下载约 \(sizeText(browse.estimatedMegabytes)) · 识别完的歌单会陆续出现在左边")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle("同时做音频指纹核对", isOn: $browse.shazam)
                .toggleStyle(.checkbox).font(.system(size: 12.5))
                .help("用 Shazam 再核对一遍，更准，但每场多花几分钟；连续识别很多场时容易被限流。")
            Button("取消选择") { browse.clearSelection() }
                .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.secondary)
            Button {
                start()
            } label: {
                if starting { ProgressView().controlSize(.small).tint(.white) } else { Text("识别 \(count) 场") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(count == 0 || starting)
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator))
        .shadow(color: .black.opacity(0.16), radius: 22, y: 10)
    }

    private func start() {
        starting = true
        Task {
            let added = await browse.recognizeSelected()
            starting = false
            if added > 0 { ui.show(toast: "已加入识别队列：\(added) 场，新的先识别") }
        }
    }

    private func hours(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60
        return h > 0 ? "\(h) 小时 \(m) 分" : "\(m) 分钟"
    }

    private func minutesText(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分" : "\(minutes) 分钟"
    }

    private func sizeText(_ megabytes: Int) -> String {
        megabytes >= 1000 ? String(format: "%.1f GB", Double(megabytes) / 1000) : "\(megabytes) MB"
    }
}

/// 一场回放：勾选框、封面、日期、标题、时长、识别状态。点整行就是勾选（Shift 连选）。
private struct BrowseRow: View {
    var video: RemoteVideo
    var status: BrowseModel.Status
    var selected: Bool
    var toggle: (_ extend: Bool) -> Void
    var open: (_ jobID: String) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            Checkbox(checked: selected) { toggle(NSEvent.modifierFlags.contains(.shift)) }
                .disabled(!status.selectable)
                .opacity(status.selectable ? 1 : 0.3)
            Artwork(url: video.coverURL, seed: video.bvid, size: 40, corner: 6)
            Text(shortDate(video.date))
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 70, alignment: .leading)
            Text(video.title).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Text(formatTime(Double(video.duration))).font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            statusView.frame(width: 140, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: Theme.rowHeight)
        .background(selected ? Theme.accentFaint : (hovering && status.selectable ? Theme.hover : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            if case let .done(_, id) = status { open(id) } else { toggle(NSEvent.modifierFlags.contains(.shift)) }
        }
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .contextMenu {
            if case let .done(_, id) = status { Button("打开歌单") { open(id) } }
            if status.selectable { Button(selected ? "取消选择" : "选择") { toggle(false) } }
            Link("在 B 站打开", destination: URL(string: video.url)!)
        }
    }

    @ViewBuilder private var statusView: some View {
        switch status {
        case .notRecognized:
            Text("未识别").font(.system(size: 11.5)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])).foregroundStyle(.tertiary))
        case .failed:
            Badge(text: "上次失败，可重试", color: .orange)
        case let .queued(position):
            Text("排队中 · 第 \(position) 个").font(.system(size: 11.5)).foregroundStyle(.secondary)
        case let .running(progress):
            HStack(spacing: 6) {
                ProgressView(value: progress).frame(width: 46).tint(Theme.accent)
                Text("识别中 \(Int(progress * 100))%").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.accent)
                    .monospacedDigit()
            }
        case let .done(songs, id):
            Button { open(id) } label: {
                Label("\(songs) 首 · 打开", systemImage: "checkmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
    }
}

/// 「11月28日」。
private func shortDate(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.month, .day], from: date)
    return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
}

/// 圆角勾选框（比系统的大一点、带主色）。
private struct Checkbox: View {
    var checked: Bool
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.system(size: 16))
                .foregroundStyle(checked ? Theme.accent : .secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(checked ? "已选" : "未选")
    }
}
