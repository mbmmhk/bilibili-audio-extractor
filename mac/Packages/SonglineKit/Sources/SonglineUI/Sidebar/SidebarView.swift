import AppKit
import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI

struct SidebarView: View {
    var model: SonglineAppModel
    var library: LibraryModel
    var player: PlayerModel
    @Bindable var ui: UIState
    @FocusState private var searchFocused: Bool
    @State private var deleting: Job?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 46)  // 红绿灯按钮的位置
            searchField.padding(.horizontal, 12).padding(.bottom, 14)
            UpdateCard(updates: model.updates)
                .padding(.horizontal, 12).padding(.bottom, 12)
                .animation(Theme.Motion.standard, value: model.updates.availableUpdate)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    NavRow(title: "识别新回放", systemImage: "plus.circle.fill", selected: !ui.isSearching && ui.route == .recognize,
                           tint: Theme.accent) { ui.go(.recognize, library: library) }
                    NavRow(title: "我喜欢的歌", systemImage: "heart.fill", count: model.store.favorites.count,
                           selected: !ui.isSearching && ui.route == .favorites) { ui.go(.favorites, library: library) }
                    NavRow(title: "最近播放", systemImage: "clock.fill",
                           selected: !ui.isSearching && ui.route == .recent) { ui.go(.recent, library: library) }

                    if !library.activeJobs.isEmpty { queue }

                    Text("直播回放")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 18)
                        .padding(.bottom, 4)

                    if finishedJobs.isEmpty {
                        Text("识别过的直播回放会出现在这里")
                            .font(.caption).foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                    }
                    ForEach(finishedJobs) { job in
                        JobRow(job: job, selected: !ui.isSearching && ui.route == .job(job.id),
                               playing: player.current?.jobID == job.id && player.isPlaying,
                               isNew: library.unseenFinished.contains(job.id)) {
                            ui.go(.job(job.id), library: library)
                        }
                        .contextMenu { menu(for: job) }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
                .animation(Theme.Motion.standard, value: library.visibleJobs.map(\.id))
                .animation(Theme.Motion.standard, value: library.activeJobs.map(\.id))
            }
            .scrollIndicators(.never)
            Divider().opacity(0.5)
            VersionFooter(updates: model.updates) { ui.show(toast: $0) }
                .padding(.horizontal, 12)
        }
        .background(VisualEffect(material: .sidebar))
        .onChange(of: ui.focusSearchRequest) { searchFocused = true }
        .confirmationDialog("删除「\(deleting?.title ?? "")」？",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("删除", role: .destructive) {
                if let job = deleting {
                    if ui.route == .job(job.id) { ui.go(.recognize, library: library) }
                    Task { try? await library.delete(job) }
                }
            }
        } message: {
            Text("只删除识别记录，收藏的歌会保留，重新识别后还能播放。")
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
            TextField("搜索歌名、原唱", text: $ui.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
            if ui.isSearching {
                Button { ui.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Text("⌘F").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(searchFocused ? 0.09 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(searchFocused ? Theme.accent.opacity(0.5) : .clear, lineWidth: 1.5))
        .animation(Theme.Motion.hover, value: searchFocused)
    }

    /// 识别完（或失败、取消）的记录；还在识别的放在上面的「识别中」里。
    private var finishedJobs: [Job] { library.visibleJobs.filter(\.isFinished) }

    /// 识别队列：正在识别的在最上面，后面按加入的顺序排队。
    private var queue: some View {
        let active = library.activeJobs
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(active.count == 1 ? "识别中" : "识别中 · 还有 \(active.count) 场")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 4)
            VStack(spacing: 2) {
                ForEach(Array(active.enumerated()), id: \.element.id) { index, job in
                    QueueRow(job: job, position: index + 1, selected: !ui.isSearching && ui.route == .job(job.id),
                             open: { ui.go(.job(job.id), library: library) },
                             cancel: { Task { await library.cancel(job) } })
                        .contextMenu { menu(for: job) }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.hover.opacity(0.7)))
        }
    }

    @ViewBuilder private func menu(for job: Job) -> some View {
        Button("播放") { player.play(job.tracks) }.disabled(job.timeline.isEmpty)
        Button("加入播放队列") { player.addToQueue(job.tracks) }.disabled(job.timeline.isEmpty)
        Divider()
        Button("复制时间轴") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(job.timelineText, forType: .string)
            ui.show(toast: "已复制时间轴")
        }
        .disabled(job.timeline.isEmpty)
        if let url = URL(string: job.url) { Link("在 B 站打开", destination: url) }
        Divider()
        if job.isFinished {
            Button("重新识别") { Task { try? await library.rerun(job) } }
        } else {
            Button("取消识别") { Task { await library.cancel(job) } }
        }
        Button("删除…", role: .destructive) { deleting = job }
    }
}

private struct NavRow: View {
    var title: String
    var systemImage: String
    var count: Int? = nil
    var selected: Bool
    var tint: Color = .secondary
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Theme.accent : tint)
                    .frame(width: 18)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
                if let count, count > 0 {
                    Text("\(count)").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RowBackground(selected: selected, hovering: hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
    }
}

/// 识别队列里的一场：正在识别的显示进度条，排队的显示第几个；悬停时可以移出队列。
private struct QueueRow: View {
    var job: Job
    var position: Int
    var selected: Bool
    var open: () -> Void
    var cancel: () -> Void
    @State private var hovering = false

    private var running: Bool { job.stage != .queued }

    var body: some View {
        HStack(spacing: 9) {
            Artwork(url: job.video?.coverURL, seed: job.id, size: 32, corner: 6)
                .opacity(running ? 1 : 0.75)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.video == nil ? "解析中…" : job.shortTitle)
                    .font(.system(size: 12, weight: running ? .semibold : .regular)).lineLimit(1)
                if running {
                    ProgressView(value: job.progress).controlSize(.mini).tint(Theme.accent)
                    Text(job.message.isEmpty ? "准备中…" : job.message)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                    if job.isSlowed {
                        SettingsLink {
                            Label("你在用电脑，放慢中", systemImage: "tortoise").symbolRenderingMode(.monochrome)
                                .font(.system(size: 10)).foregroundStyle(Theme.notice).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("为了不让电脑卡，识别特意放慢了；离开电脑 2 分钟后全速。点这里可以在设置里改。")
                        .transition(.opacity)
                    }
                } else {
                    Text("排队中 · 第 \(position) 个").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if hovering {
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Theme.hover))
                }
                .buttonStyle(.plain)
                .help(running ? "取消识别" : "移出队列")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .background(RowBackground(selected: selected, hovering: hovering))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
        .animation(Theme.Motion.standard, value: job.isSlowed)
        .help(job.title)
    }
}

private struct JobRow: View {
    var job: Job
    var selected: Bool
    var playing: Bool
    /// 刚识别完、还没点开看过。
    var isNew = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Artwork(url: job.video?.coverURL, seed: job.id, size: 38, corner: 6)
                    .overlay(alignment: .bottomTrailing) {
                        if playing {
                            EqualizerBars(playing: true, color: .white)
                                .padding(3)
                                .background(Circle().fill(Theme.accent))
                                .offset(x: 4, y: 4)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(job.shortTitle)
                            .font(.system(size: 12.5, weight: selected || isNew ? .semibold : .regular))
                            .lineLimit(1)
                        if isNew {
                            Text("新").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(Theme.accent))
                        }
                    }
                    subtitle
                }
                Spacer(minLength: 0)
                status
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RowBackground(selected: selected, hovering: hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(job.title)
        .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
    }

    @ViewBuilder private var subtitle: some View {
        switch job.stage {
        case .done:
            Text([job.video?.owner, "\(job.timeline.count) 首"].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        case .failed:
            Text("识别失败").font(.system(size: 11)).foregroundStyle(.red)
        case .cancelled:
            Text("已取消").font(.system(size: 11)).foregroundStyle(.secondary)
        default:
            Text(job.message.isEmpty ? "排队中" : job.message)
                .font(.system(size: 11)).foregroundStyle(Theme.accent).lineLimit(1)
        }
    }

    @ViewBuilder private var status: some View {
        if !job.isFinished {
            ProgressRing(progress: job.progress).frame(width: 16, height: 16)
        } else if job.stage == .failed {
            Circle().fill(.red).frame(width: 7, height: 7)
        }
    }
}

/// 侧边栏行的选中 / 悬停底色。
struct RowBackground: View {
    var selected: Bool
    var hovering: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(selected ? Theme.accentSoft : (hovering ? Theme.hover : .clear))
    }
}
