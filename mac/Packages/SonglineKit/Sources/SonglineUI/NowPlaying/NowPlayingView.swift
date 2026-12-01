import AppKit
import SonglineCore
import SonglinePlayer
import SonglineState
import SwiftUI

/// 歌词页：盖住整个窗口，封面颜色铺满背景，右边逐句滚动的歌词。
struct NowPlayingView: View {
    var model: SonglineAppModel
    var library: LibraryModel
    var player: PlayerModel
    var ui: UIState
    var track: Track
    @State private var lyrics: Lyrics?
    @State private var loadFailed = false

    private var tint: Color { ArtworkStore.shared.color(for: track.coverURL) ?? Theme.accent }

    var body: some View {
        ZStack {
            background
            HStack(spacing: 56) {
                left.frame(width: 340)
                LyricsColumn(lines: lines, player: player, failed: loadFailed, loading: lyrics == nil && !loadFailed)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 64)
            .padding(.top, 70)
            .padding(.bottom, 40)

            VStack {
                HStack {
                    Button { ui.showNowPlaying = false } label: {
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                    }
                    .buttonStyle(IconButtonStyle(size: 34))
                    .help("收起（Esc 或 ⌘L）")
                    Spacer()
                }
                .padding(.leading, 84)  // 让开红绿灯按钮
                .padding(.top, 10)
                Spacer()
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: track.jobID) { await load() }
        .gesture(DragGesture(minimumDistance: 40).onEnded { if $0.translation.height > 120 { ui.showNowPlaying = false } })
    }

    /// 这首歌前后各多留几秒，免得第一句被切掉。
    private var lines: [Segment] {
        lyrics?.lines(from: track.start - 3, to: track.end + 3) ?? []
    }

    private func load() async {
        lyrics = nil
        loadFailed = false
        do { lyrics = try await library.lyrics(for: track.jobID) } catch { loadFailed = true }
    }

    private var background: some View {
        ZStack {
            Color.black
            GeometryReader { geo in
                if let image = ArtworkStore.shared.blurredImage(for: track.coverURL) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .saturation(1.4)
                        .transition(.opacity)
                }
            }
            // 左上偏封面主色，右下压暗，保证白色歌词在任何封面上都看得清。
            LinearGradient(colors: [tint.opacity(0.2), .black.opacity(0.45), .black.opacity(0.7)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: track.coverURL)
    }

    private var left: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 0)
            Artwork(url: track.coverURL, seed: track.jobID, size: 340, corner: 18)
                .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                .scaleEffect(player.isPlaying ? 1 : 0.92)
                .animation(.spring(response: 0.5, dampingFraction: 0.7), value: player.isPlaying)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(track.title).font(.system(size: 24, weight: .bold)).lineLimit(2)
                    Text(track.artist.isEmpty ? "未知原唱" : track.artist)
                        .font(.system(size: 15)).foregroundStyle(.secondary)
                    Text(player.isBetweenSongs ? "聊天中 · \(track.shortAlbumTitle)" : track.shortAlbumTitle)
                        .font(.system(size: 12.5)).foregroundStyle(player.isBetweenSongs ? Theme.accent : .secondary)
                        .lineLimit(1)
                }
                Spacer()
                FavoriteButton(model: model, track: track, ui: ui, size: 34)
            }
            .animation(Theme.Motion.standard, value: track.id)
            Scrubber(player: player, track: track, tint: .white)
            TransportControls(player: player, size: .large).frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }
}

/// 歌词列：当前句放大居中，唱过的变淡，点一句跳过去。
private struct LyricsColumn: View {
    var lines: [Segment]
    var player: PlayerModel
    var failed: Bool
    var loading: Bool
    /// 用户最近一次用滚轮翻歌词的时间。翻的时候不自动滚回来，停手 3 秒后再回到当前句。
    @State private var userScrolledAt = Date.distantPast
    @State private var settleTask: Task<Void, Never>?

    private var current: Int? { Lyrics(segments: []).index(at: player.time + 0.3, in: lines) }

    var body: some View {
        if loading {
            ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if failed || lines.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "text.quote").font(.system(size: 34)).foregroundStyle(.tertiary)
                Text(failed ? "歌词加载失败" : "这首没有转写出歌词").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Color.clear.frame(height: 180)
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            LyricLine(text: line.text, start: line.start, state: state(of: i)) {
                                player.seek(to: line.start)
                                if !player.isPlaying { player.resume() }
                            }
                            .id(i)
                        }
                        Color.clear.frame(height: 220)
                        Text("歌词来自语音转写，可能有错字。")
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                            .padding(.bottom, 40)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                             .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .onChange(of: current) { _, i in
                    guard let i, Date().timeIntervalSince(userScrolledAt) > 3 else { return }
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { proxy.scrollTo(i, anchor: .center) }
                }
                .background(ScrollWheelWatcher {
                    userScrolledAt = Date()
                    settleTask?.cancel()
                    settleTask = Task {
                        try? await Task.sleep(for: .seconds(3))
                        guard !Task.isCancelled, let i = current else { return }
                        withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) { proxy.scrollTo(i, anchor: .center) }
                    }
                })
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
        }
    }

    private func state(of i: Int) -> LyricLine.State {
        guard let current else { return .upcoming }
        return i == current ? .current : (i < current ? .past : .upcoming)
    }
}

private struct LyricLine: View {
    enum State { case past, current, upcoming }
    var text: String
    var start: Double
    var state: State
    var seek: () -> Void
    @SwiftUI.State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text)
                .font(.system(size: state == .current ? 30 : 24, weight: .bold))
                .foregroundStyle(.white.opacity(state == .current ? 1 : (state == .past ? 0.3 : 0.5)))
                .scaleEffect(state == .current ? 1 : 0.97, anchor: .leading)
                .shadow(color: state == .current ? .white.opacity(0.25) : .clear, radius: 12)
            if hovering {
                Text(formatTime(start)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(hovering ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
        .onTapGesture(perform: seek)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: state)
        .help("从这一句开始播放")
    }
}

/// 窗口里有滚轮滚动时通知一下（歌词页用来暂停自动滚动）。只在这个视图存在时监听。
private struct ScrollWheelWatcher: NSViewRepresentable {
    var onScroll: () -> Void

    func makeNSView(context: Context) -> NSView {
        context.coordinator.install()
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onScroll = onScroll
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScroll: onScroll) }

    @MainActor
    final class Coordinator {
        var onScroll: () -> Void
        private var monitor: Any?

        init(onScroll: @escaping () -> Void) { self.onScroll = onScroll }

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.onScroll() }
                return event
            }
        }

        func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
