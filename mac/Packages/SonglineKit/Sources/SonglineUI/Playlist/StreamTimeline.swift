import SonglineCore
import SonglinePlayer
import SwiftUI

/// 整场直播的时间轴：每首歌按真实时间画成一段，中间空白是聊天。
/// 悬停看歌名，点击从那首开始播；正在播这场时有播放头。
struct StreamTimeline: View {
    var job: Job
    var duration: Double
    var player: PlayerModel
    @State private var hover: (x: CGFloat, index: Int?)?

    private var playingHere: Bool { player.current?.jobID == job.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    ForEach(Array(job.timeline.enumerated()), id: \.offset) { i, e in
                        let x = width * e.start / duration
                        let w = max(3, width * (e.end - e.start) / duration)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color(for: i, entry: e))
                            .frame(width: w, height: hover?.index == i ? 18 : 12)
                            .offset(x: x)
                    }
                    if playingHere {
                        Capsule().fill(.primary)
                            .frame(width: 2.5, height: 22)
                            .offset(x: width * min(player.time / duration, 1) - 1)
                            .shadow(color: .black.opacity(0.2), radius: 2)
                    }
                    if let hover {
                        tooltip(at: hover, width: width)
                    }
                }
                .frame(height: 22)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(p): hover = (p.x, index(at: p.x, width: width))
                    case .ended: hover = nil
                    }
                }
                .onTapGesture { location in
                    if let i = index(at: location.x, width: width) { player.play(job.tracks, startAt: i) }
                }
                .animation(Theme.Motion.hover, value: hover?.index)
            }
            .frame(height: 22)
            HStack {
                Text("0:00")
                Spacer()
                Text("整场 \(formatTime(duration)) · 唱歌 \(formatTime(singing)) · \(job.timeline.count) 首")
                Spacer()
                Text(formatTime(duration))
            }
            .font(.system(size: 10.5)).foregroundStyle(.tertiary).monospacedDigit()
        }
        .padding(.vertical, 4)
    }

    private var singing: Double { job.timeline.reduce(0) { $0 + $1.duration } }

    private func color(for i: Int, entry: TimelineEntry) -> Color {
        if player.current?.jobID == job.id, player.current?.index == i { return Theme.accent }
        if entry.song == nil { return Color.primary.opacity(0.18) }
        // 只有正在播的那首用主色，其他歌用灰阶（把握不大的更浅）。
        return Color.primary.opacity(entry.confidence < 0.6 ? 0.28 : 0.45)
    }

    private func index(at x: CGFloat, width: CGFloat) -> Int? {
        let t = Double(x / width) * duration
        // 悬停区域放宽 1% 的时长，短歌也好点中。
        let slack = duration * 0.01
        return job.timeline.firstIndex { t >= $0.start - slack && t <= $0.end + slack }
    }

    @ViewBuilder private func tooltip(at hover: (x: CGFloat, index: Int?), width: CGFloat) -> some View {
        let t = Double(hover.x / width) * duration
        let text: String = {
            // 识别还在进行时歌单会变：悬停时记下的位置可能已经不存在了。
            guard let i = hover.index, job.timeline.indices.contains(i) else { return "\(formatTime(t)) · 聊天" }
            let e = job.timeline[i]
            return "\(formatTime(e.start)) · \(e.title)" + (e.artist.isEmpty ? "" : " - \(e.artist)")
        }()
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .offset(x: min(max(0, hover.x - 60), width - 160), y: -26)
            .allowsHitTesting(false)
    }
}
