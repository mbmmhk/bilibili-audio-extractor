import AppKit
import SwiftUI

/// 整个 App 的配色、尺寸和动效。改外观先改这里。
public enum Theme {
    // MARK: 颜色

    /// 主色：珊瑚粉。只用在主按钮和「正在播放」上，其他地方用系统的灰阶，免得满屏粉色。
    public static let accent = Color(red: 0.93, green: 0.33, blue: 0.47)
    public static let accentSoft = accent.opacity(0.14)
    public static let accentFaint = accent.opacity(0.07)

    /// 页面背景（随深浅色模式变化）。
    static let canvas = Color(nsColor: .windowBackgroundColor)
    /// 行悬停、卡片等轻微突出的底色。
    static let hover = Color.primary.opacity(0.055)
    /// 选中的行（侧边栏、浏览页勾选的行）：中性灰，和 Finder、音乐 App 一样。
    static let selection = Color.primary.opacity(0.09)
    static let separator = Color.primary.opacity(0.08)
    static let warning = Color(red: 0.95, green: 0.6, blue: 0.2)
    /// 「可能是放的歌」这类提示。
    static let notice = Color(red: 0.42, green: 0.5, blue: 0.95)

    // MARK: 尺寸

    static let sidebarWidth: CGFloat = 240
    static let pagePadding: CGFloat = 32
    static let rowHeight: CGFloat = 52
    static let corner: CGFloat = 10
    /// 按钮圆角：和系统按钮一样是圆角矩形，不用胶囊。
    static let buttonCorner: CGFloat = 7
    static let coverCorner: CGFloat = 8
    /// 浮动播放条的高度，内容区底部要留出这么多空间。
    static let playerBarHeight: CGFloat = 72
    static let playerBarInset: CGFloat = 14

    // MARK: 动效

    enum Motion {
        /// 一般的状态切换。
        static let standard = Animation.spring(response: 0.34, dampingFraction: 0.86)
        /// 面板、页面展开。
        static let panel = Animation.spring(response: 0.42, dampingFraction: 0.88)
        /// 悬停反馈要快。
        static let hover = Animation.easeOut(duration: 0.12)
    }
}

extension Color {
    /// 在颜色上叠一层白（正数）或黑（负数），用于从封面颜色派生出背景色。
    func mixed(with other: Color, amount: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .gray
        let t = CGFloat(min(max(amount, 0), 1))
        return Color(
            red: a.redComponent + (b.redComponent - a.redComponent) * t,
            green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
            blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t
        )
    }
}
