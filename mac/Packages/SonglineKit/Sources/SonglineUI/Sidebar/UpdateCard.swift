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
