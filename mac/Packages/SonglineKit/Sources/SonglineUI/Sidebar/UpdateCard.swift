import SonglineState
import SonglineUpdate
import SwiftUI

/// 侧边栏顶部的「有新版本」卡片：更新并重启 / 以后再说；下载时显示进度。
struct UpdateCard: View {
    var updates: UpdateModel

    var body: some View {
        if let info = updates.availableUpdate {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("有新版本").font(.system(size: 12.5, weight: .semibold))
                        Text(info.version).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                if !info.notes.isEmpty {
                    Text(info.notes)
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(info.notes)
                }
                content(info)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accentFaint))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.accent.opacity(0.18)))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func content(_ info: UpdateInfo) -> some View {
        switch updates.state {
        case let .downloading(_, fraction):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: fraction).tint(Theme.accent)
                Text("正在下载 \(Int(fraction * 100))%").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在重启…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        default:
            if let error = updates.installError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Button(updates.installError == nil ? "更新并重启" : "再试一次") { Task { await updates.install() } }
                    .buttonStyle(SmallPrimaryButtonStyle())
                    .help("下载新版本（约 17 MB），退出后自动换上并重新打开。识别记录和收藏都会保留。")
                Button("以后") { withAnimation(Theme.Motion.standard) { updates.dismiss() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
    }
}

/// 卡片里用的小号主按钮。
private struct SmallPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Theme.Motion.hover, value: configuration.isPressed)
    }
}

/// 侧边栏最下面一行：当前版本，以及「检查更新」。朋友问「你装的是哪一版」时也看这里。
struct VersionFooter: View {
    var updates: UpdateModel
    /// 检查完的结果（「已经是最新版」或出错原因）用底部提示告诉用户。
    var report: (String) -> Void
    @State private var hovering = false

    private var checking: Bool { updates.state == .checking }

    var body: some View {
        HStack(spacing: 6) {
            Text(updates.enabled ? "版本 \(updates.installed.version)" : "开发版")
                .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(1)
                .textSelection(.enabled)
                .help(updates.enabled ? "构建号 \(updates.installed.build)" : "在 Xcode 里运行的开发版不检查更新")
            Spacer(minLength: 4)
            if updates.enabled {
                Button {
                    Task {
                        let result = await updates.checkNow()
                        // 有新版本时上面会出卡片，不用再提示。
                        if updates.availableUpdate == nil, !result.isEmpty { report(result) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if checking {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10, weight: .semibold))
                        }
                        Text(checking ? "正在检查…" : "检查更新").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(hovering ? Theme.accent : .secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(hovering ? Theme.accentFaint : .clear))
                }
                .buttonStyle(.plain)
                .disabled(checking || updates.availableUpdate != nil)
                .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
                .help("看看有没有新版本（也可以用菜单「Songline → 检查更新…」）")
            }
        }
        .frame(height: 36)
    }
}
