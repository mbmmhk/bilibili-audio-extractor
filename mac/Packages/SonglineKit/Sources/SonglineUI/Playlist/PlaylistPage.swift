import AppKit
import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI

/// 一场直播回放 = 一张歌单。
struct PlaylistPage: View {
    var job: Job
    var model: SonglineAppModel
    var library: LibraryModel
    var player: PlayerModel
    var ui: UIState
    @State private var deleting = false
    /// 正在修正的那首（时间线里的位置）。
    @State private var fixing: FixTarget?

    private struct FixTarget: Identifiable {
        var index: Int
        var id: Int { index }
    }

    private var tint: Color { ArtworkStore.shared.color(for: job.video?.coverURL) ?? Theme.accent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 22) {
                    if !job.isFinished { RecognitionProgress(job: job) { Task { await library.cancel(job) } } }
                    if job.stage == .failed { failure }
                    if !job.timeline.isEmpty, let duration = job.video?.duration, duration > 0 {
                        StreamTimeline(job: job, duration: Double(duration), player: player)
                    }
                    if !job.timeline.isEmpty {
                        TrackTable(items: items, model: model, player: player, ui: ui,
                                   onFix: job.isFinished ? { fixing = FixTarget(index: $0.track.index) } : nil)
                    } else if job.isFinished, job.stage == .done {
                        ContentUnavailableView("这场没有识别出歌", systemImage: "music.note",
                                               description: Text("可能是纯聊天或纯伴奏。可以打开「音频指纹交叉核对」再识别一次。"))
                    }
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, Theme.playerBarHeight + 40)
            }
        }
        .scrollIndicators(.automatic)
        .background(alignment: .top) {
            // 从封面取色的背景，往下淡出。
            LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.1), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 420)
                .animation(.easeInOut(duration: 0.6), value: tint)
                .ignoresSafeArea()
        }
        .sheet(item: $fixing) { target in
            if job.timeline.indices.contains(target.index) {
                FixSongSheet(job: job, index: target.index, library: library, player: player, ui: ui)
            }
        }
        .confirmationDialog("删除「\(job.title)」？", isPresented: $deleting) {
            Button("删除", role: .destructive) {
                ui.go(.recognize, library: library)
                Task { try? await library.delete(job) }
            }
        } message: {
            Text("只删除识别记录，收藏的歌会保留，重新识别后还能播放。")
        }
    }

    private var items: [TrackItem] {
        zip(job.tracks, job.timeline).map { track, entry in
            TrackItem(track: track, confidence: entry.confidence, alternatives: entry.alternatives,
                      edited: entry.edited, voiceSuspect: entry.voiceSuspect, time: formatTime(entry.start))
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .bottom, spacing: 26) {
            Artwork(url: job.video?.coverURL, seed: job.id, size: 196, corner: 14)
                .shadow(color: tint.opacity(0.45), radius: 24, y: 12)
            VStack(alignment: .leading, spacing: 10) {
                Badge(text: "直播回放", color: Theme.accent)
                Text(job.title)
                    .font(.system(size: 28, weight: .bold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                Text(details).font(.system(size: 13)).foregroundStyle(.secondary)
                actions.padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 52)
        .padding(.bottom, 24)
    }

    private var details: String {
        var parts: [String] = []
        if let owner = job.video?.owner { parts.append(owner) }
        if !job.timeline.isEmpty { parts.append("\(job.timeline.count) 首") }
        let suspects = job.timeline.filter(\.voiceSuspect).count
        if suspects > 0 { parts.append("\(suspects) 首可能是放的歌") }
        if let d = job.video?.duration { parts.append(formatTime(Double(d))) }
        return parts.joined(separator: "  ·  ")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                if player.current?.jobID == job.id { player.togglePlay() } else { player.play(job.tracks) }
            } label: {
                Label(isPlayingHere ? "暂停" : "播放全部", systemImage: isPlayingHere ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(job.timeline.isEmpty)

            ToggleChip(title: "只听歌", systemImage: "forward.end.alt",
                       isOn: Binding(get: { player.mode == .songsOnly }, set: { player.mode = $0 ? .songsOnly : .wholeStream }),
                       help: "打开：一首唱完直接跳下一首，跳过中间的聊天（⇧⌘S）")

            Menu {
                Button("加入播放队列") { player.addToQueue(job.tracks) }.disabled(job.timeline.isEmpty)
                Button("复制时间轴") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.timelineText, forType: .string)
                    ui.show(toast: "已复制时间轴，可以直接贴到评论区")
                }
                .disabled(job.timeline.isEmpty)
                if let url = URL(string: job.url) { Link("在 B 站打开", destination: url) }
                Divider()
                if job.isFinished {
                    Button("重新识别") { Task { try? await library.rerun(job) } }
                }
                Button("删除…", role: .destructive) { deleting = true }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.primary.opacity(0.06)))
            .fixedSize()
        }
    }

    private var isPlayingHere: Bool { player.current?.jobID == job.id && player.isPlaying }

    private var failure: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.title3)
            VStack(alignment: .leading, spacing: 8) {
                Text("识别失败").font(.headline)
                Text(job.error ?? "未知错误").foregroundStyle(.secondary).textSelection(.enabled)
                Button("重新识别") { Task { try? await library.rerun(job) } }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.accent))
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(.red.opacity(0.07)))
    }
}

// MARK: - 识别进度

/// 识别中：步骤条 + 当前步骤的说明。
private struct RecognitionProgress: View {
    var job: Job
    var cancel: () -> Void

    private static let steps: [(Stage, String)] = [
        (.resolving, "解析"), (.downloading, "下载音频"), (.transcribing, "识别歌词"), (.matching, "匹配歌曲"), (.verifying, "指纹核对"),
    ]

    private var currentIndex: Int {
        Self.steps.firstIndex { $0.0 == job.stage } ?? (job.stage == .queued ? -1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                ProgressRing(progress: job.progress, lineWidth: 3).frame(width: 22, height: 22)
                Text("\(Int(job.progress * 100))%").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(job.message.isEmpty ? "排队中…" : job.message).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("取消", action: cancel).buttonStyle(SecondaryButtonStyle())
            }
            HStack(spacing: 6) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, step in
                    if !(step.0 == .verifying && !job.options.shazam) {
                        VStack(alignment: .leading, spacing: 6) {
                            Capsule()
                                .fill(i < currentIndex ? Theme.accent : (i == currentIndex ? Theme.accent.opacity(0.55) : Color.primary.opacity(0.1)))
                                .frame(height: 4)
                            Text(step.1).font(.system(size: 11, weight: i == currentIndex ? .semibold : .regular))
                                .foregroundStyle(i <= currentIndex ? .primary : .tertiary)
                        }
                    }
                }
            }
            Text("识别出的歌会陆续出现在下面，全部转写完后会整体校正一遍。")
                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).fill(Theme.accentFaint))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.accent.opacity(0.15)))
        .animation(Theme.Motion.standard, value: job.stage)
    }
}
