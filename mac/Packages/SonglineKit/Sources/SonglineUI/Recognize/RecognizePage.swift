import AppKit
import SonglineCore
import SonglineState
import SwiftUI

/// 识别新回放：一个大输入框；剪贴板里有 B 站链接时直接提示；下面是正在识别的回放。
/// 贴的视频属于某个合集、或者 UP 主有合集 / 系列时，多出一张卡片，可以去浏览、挑几场一起识别。
struct RecognizePage: View {
    var model: SonglineAppModel
    var library: LibraryModel
    var ui: UIState
    @State private var text = ""
    @AppStorage("shazam") private var shazam = true
    @State private var busy = false
    @State private var error: String?
    @State private var clipboard: String?
    /// 输入框里的链接指向什么（有可以浏览的合集 / 系列时才有）。
    @State private var found: LinkLookup?
    @State private var lookingUp = false
    @FocusState private var focused: Bool

    private var running: [Job] { library.jobs.filter { !$0.isFinished } }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Spacer(minLength: 70)
                hero
                input
                if let found { LinkCard(found: found) { ui.openBrowse(found, library: library) } }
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
        .animation(Theme.Motion.standard, value: found)
        .task(id: text) { await lookUp(text) }
        .animation(Theme.Motion.standard, value: running.map(\.id))
        .onAppear {
            if let link = ui.pendingLink {
                text = link
                ui.pendingLink = nil
            }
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
            Text("粘贴 B 站直播回放的链接，也可以粘贴 UP 主主页、合集或系列的链接，挑几场一起识别。")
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
                if busy { ProgressView().controlSize(.small).tint(.white) } else { Text(isBrowseLink ? "浏览" : "开始识别") }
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

    private var isBrowseLink: Bool { LibraryModel.isBrowseLink(text) }

    /// 停止输入半秒后查一下链接：属于哪个 UP 主、在不在合集里。查不到不打扰（只是少一张卡片）。
    private func lookUp(_ value: String) async {
        let link = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard BiliLink.looksLikeVideo(link) || LibraryModel.isBrowseLink(link) else {
            found = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        lookingUp = true
        defer { lookingUp = false }
        let result = try? await library.lookup(link)
        guard !Task.isCancelled else { return }
        found = result.flatMap { $0.canBrowse ? $0 : nil }
    }

    private func submit(_ value: String) {
        guard !busy, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        error = nil
        Task {
            // UP 主主页、合集、系列：去浏览页挑。
            if LibraryModel.isBrowseLink(value) {
                do {
                    let result: LinkLookup
                    if let found { result = found } else { result = try await library.lookup(value) }
                    if result.canBrowse {
                        ui.openBrowse(result, library: library)
                        text = ""
                    } else {
                        self.error = "这位 UP 主还没有公开的合集或系列，可以直接粘贴某一场回放的链接。"
                    }
                } catch {
                    self.error = error.localizedDescription
                }
                busy = false
                return
            }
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

/// 「这场属于合集…」卡片：贴的视频是谁的、在哪个合集里，点「浏览全部回放」去挑。
private struct LinkCard: View {
    var found: LinkLookup
    var browse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let video = found.video {
                HStack(spacing: 12) {
                    Artwork(url: video.coverURL, seed: video.bvid, size: 52, corner: 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text([found.owner?.name, formatTime(Double(video.duration))].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                Divider()
            }
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accentSoft))
                VStack(alignment: .leading, spacing: 3) {
                    Text(headline).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("浏览全部回放", action: browse)
                    .buttonStyle(PrimaryButtonStyle())
                    .controlSize(.small)
            }
            if found.video != nil {
                Text("只想识别这一场？直接点上面的「开始识别」。")
                    .font(.system(size: 11.5)).foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .shadow(color: .black.opacity(0.07), radius: 14, y: 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var headline: String {
        if let source = found.source { return "\(found.video == nil ? "" : "这场属于")\(source.kindName)「\(source.title)」" }
        return "UP 主「\(found.owner?.name ?? "")」有 \(found.sources.count) 个合集 / 系列"
    }

    private var detail: String {
        if let source = found.source {
            let others = found.sources.count(where: { $0.key != source.key })
            return "共 \(source.total) 个视频" + (others > 0 ? " · UP 主还有 \(others) 个合集 / 系列" : "")
        }
        return found.sources.prefix(3).map { "\($0.title)（\($0.total)）" }.joined(separator: "、")
    }
}
