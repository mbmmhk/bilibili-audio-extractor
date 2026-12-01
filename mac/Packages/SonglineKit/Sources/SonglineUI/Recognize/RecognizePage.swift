import AppKit
import SonglineCore
import SonglineState
import SwiftUI

/// 识别新回放：一个大输入框；剪贴板里有 B 站链接时直接提示；下面是正在识别的回放。
struct RecognizePage: View {
    var model: SonglineAppModel
    var library: LibraryModel
    var ui: UIState
    @State private var text = ""
    @AppStorage("shazam") private var shazam = true
    @State private var busy = false
    @State private var error: String?
    @State private var clipboard: String?
    @FocusState private var focused: Bool

    private var running: [Job] { library.jobs.filter { !$0.isFinished } }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Spacer(minLength: 70)
                hero
                input
                if let clipboard, clipboard != BiliLink.extract(from: text) { clipboardSuggestion(clipboard) }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5)).foregroundStyle(.red)
                        .transition(.opacity)
                }
                HStack(spacing: 18) {
                    Toggle(isOn: $shazam) {
                        Text("音频指纹交叉核对").font(.system(size: 12.5))
                    }
                    .toggleStyle(.switch).controlSize(.mini)
                    .help("用 Shazam 再核对一遍、补上歌词没认出的歌。更准，多花几分钟。")
                    Label("也可以把链接直接拖进窗口", systemImage: "hand.draw")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                if !running.isEmpty { inProgress.padding(.top, 20) }
                Spacer(minLength: Theme.playerBarHeight + 40)
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.pagePadding)
        }
        .animation(Theme.Motion.standard, value: clipboard)
        .animation(Theme.Motion.standard, value: running.map(\.id))
        .onAppear {
            focused = true
            readClipboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in readClipboard() }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Theme.accent, Theme.accent.mixed(with: .purple, amount: 0.35)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 76, height: 76)
                    .shadow(color: Theme.accent.opacity(0.4), radius: 18, y: 8)
                Image(systemName: "waveform").font(.system(size: 32, weight: .semibold)).foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, isActive: busy)
            }
            Text("这场直播唱了哪些歌？").font(.system(size: 30, weight: .bold))
            Text("粘贴 B 站直播回放的链接，自动听歌词、查歌名，整理成一张可以直接播放的歌单。")
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var input: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(.secondary).padding(.leading, 16)
            TextField("https://www.bilibili.com/video/BV…　或 b23.tv 短链、分享文字", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .onSubmit { submit(text) }
            Button { submit(text) } label: {
                if busy { ProgressView().controlSize(.small).tint(.white) } else { Text("开始识别") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            .padding(.trailing, 6)
        }
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .strokeBorder(focused ? Theme.accent.opacity(0.6) : Theme.separator, lineWidth: focused ? 2 : 1))
        .shadow(color: .black.opacity(focused ? 0.08 : 0.04), radius: 12, y: 4)
        .animation(Theme.Motion.hover, value: focused)
    }

    private func clipboardSuggestion(_ link: String) -> some View {
        Button { submit(link) } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard.fill").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("检测到剪贴板里的链接").font(.system(size: 12, weight: .semibold))
                    Text(link).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text("识别").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accent)
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accentFaint))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.2)))
        }
        .buttonStyle(PressScale())
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var inProgress: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("正在识别").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(running) { job in
                Button { ui.go(.job(job.id), library: library) } label: {
                    HStack(spacing: 12) {
                        Artwork(url: job.video?.coverURL, seed: job.id, size: 40, corner: 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(job.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(job.message.isEmpty ? "排队中…" : job.message).font(.system(size: 11.5))
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text("\(Int(job.progress * 100))%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(Theme.accent).contentTransition(.numericText())
                        ProgressRing(progress: job.progress).frame(width: 18, height: 18)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.hover))
                }
                .buttonStyle(PressScale())
            }
        }
    }

    private func readClipboard() {
        guard let string = NSPasteboard.general.string(forType: .string), BiliLink.looksLikeVideo(string) else {
            clipboard = nil
            return
        }
        clipboard = BiliLink.extract(from: string)
    }

    private func submit(_ value: String) {
        guard !busy, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                let job = try await library.open(value, shazam: shazam)
                text = ""
                ui.go(.job(job.id), library: library)
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
