import Foundation
import SonglineCore

/// 直播回放的标题通常是「2026-11-19 主播直播回放（晚上）」：几张歌单只差日期和括号里的场次，
/// 所以在侧边栏、播放条这种窄的地方显示成「11月19日 · 晚上 · 主播」。认不出这种格式时用原标题。
func shortStreamTitle(_ title: String, owner: String? = nil) -> String {
    let pattern = #"^(\d{4})-(\d{1,2})-(\d{1,2})\s*(.*)$"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let m = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
          let month = Range(m.range(at: 2), in: title).flatMap({ Int(title[$0]) }),
          let day = Range(m.range(at: 3), in: title).flatMap({ Int(title[$0]) }),
          let restRange = Range(m.range(at: 4), in: title)
    else { return title }
    var rest = String(title[restRange])
    var session = ""
    if let open = rest.firstIndex(where: { "（(".contains($0) }),
       let close = rest.lastIndex(where: { "）)".contains($0) }), open < close {
        session = String(rest[rest.index(after: open)..<close])
        rest.removeSubrange(open...close)
    }
    if let owner, !owner.isEmpty { rest = rest.replacingOccurrences(of: owner, with: "") }
    rest = rest.replacingOccurrences(of: "直播回放", with: "")
        .replacingOccurrences(of: "回放", with: "")
        .trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
    return ["\(month)月\(day)日", session, rest].filter { !$0.isEmpty }.joined(separator: " · ")
}

extension Job {
    var shortTitle: String { video.map { shortStreamTitle($0.title, owner: $0.owner) } ?? title }
}

extension Track {
    var shortAlbumTitle: String { shortStreamTitle(albumTitle) }
}
