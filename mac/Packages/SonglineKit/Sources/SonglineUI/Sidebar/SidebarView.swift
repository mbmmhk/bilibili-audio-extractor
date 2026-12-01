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

                    Text("直播回放")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 18)
                        .padding(.bottom, 4)

                    if library.visibleJobs.isEmpty {
                        Text("识别过的直播回放会出现在这里")
                            .font(.caption).foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                    }
                    ForEach(library.visibleJobs) { job in
                        JobRow(job: job, selected: !ui.isSearching && ui.route == .job(job.id),
                               playing: player.current?.jobID == job.id && player.isPlaying) {
                            ui.go(.job(job.id), library: library)
                        }
                        .contextMenu { menu(for: job) }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, Theme.playerBarHeight + 24)
                .animation(Theme.Motion.standard, value: library.visibleJobs.map(\.id))
            }
            .scrollIndicators(.never)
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

private struct JobRow: View {
    var job: Job
    var selected: Bool
    var playing: Bool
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
                    Text(job.shortTitle)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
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
