import SwiftUI

/// 图标按钮：悬停时出现圆形底色，按下时缩小一点。
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, size: size, active: active)
    }

    private struct IconButtonBody: View {
        let configuration: Configuration
        let size: CGFloat
        let active: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(active ? Theme.accent : (enabled ? Color.primary.opacity(0.78) : Color.secondary.opacity(0.5)))
                .frame(width: size, height: size)
                .background(Circle().fill(hovering && enabled ? Theme.hover : .clear))
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .contentShape(Circle())
                .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
                .animation(Theme.Motion.hover, value: configuration.isPressed)
        }
    }
}

/// 主按钮：主色圆角矩形，不发光。一屏最多一个。
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryBody(configuration: configuration)
    }

    private struct PrimaryBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: Theme.buttonCorner, style: .continuous)
                    .fill(Theme.accent.opacity(!enabled ? 0.45 : (configuration.isPressed ? 0.82 : 1))))
        }
    }
}

/// 次要按钮：浅灰圆角矩形。
struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        SecondaryBody(configuration: configuration, tint: tint)
    }

    private struct SecondaryBody: View {
        let configuration: Configuration
        let tint: Color
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: Theme.buttonCorner, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (hovering ? 0.1 : 0.06))))
                .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
        }
    }
}

/// 「只听歌」这类开关：打开时深色字 + 灰底，关闭时浅色字。
struct ToggleChip: View {
    var title: String
    var systemImage: String
    @Binding var isOn: Bool
    var help: String

    var body: some View {
        Button {
            withAnimation(Theme.Motion.standard) { isOn.toggle() }
        } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isOn ? .primary : .secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: Theme.buttonCorner, style: .continuous)
                    .fill(isOn ? Theme.selection : .clear))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// 正在播放的歌旁边跳动的音柱。暂停时停住。
struct EqualizerBars: View {
    var playing: Bool
    var color: Color = Theme.accent

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !playing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3) { i in
                    let phase = playing ? (sin(t * (5.5 + Double(i) * 1.7) + Double(i)) + 1) / 2 : 0.35
                    RoundedRectangle(cornerRadius: 1)
                        .fill(color)
                        .frame(width: 3, height: 4 + 9 * phase)
                }
            }
            .frame(width: 14, height: 14, alignment: .bottom)
        }
    }
}

/// 识别进度环。
struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, min(progress, 1)))
                .stroke(Color.primary.opacity(0.55), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(Theme.Motion.standard, value: progress)
    }
}

/// 小提示（「待确认」「上次失败」）：只是有颜色的文字，不加胶囊底色。
struct Badge: View {
    var text: String
    var color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
    }
}

/// 把文字里匹配搜索词的部分标成主色。
func highlighted(_ text: String, matching query: String) -> AttributedString {
    var result = AttributedString(text)
    for term in query.split(whereSeparator: \.isWhitespace) {
        var searchStart = result.startIndex
        while searchStart < result.endIndex,
              let range = result[searchStart...].range(of: String(term), options: [.caseInsensitive, .widthInsensitive]) {
            result[range].foregroundColor = Theme.accent
            searchStart = range.upperBound
        }
    }
    return result
}
