import SonglineCore
import SonglinePlayer
import SonglineState
import SonglineStore
import SwiftUI

/// 搜索结果：歌曲 + 歌单，匹配的字高亮。
struct SearchPage: View {
    var model: SonglineAppModel
    var library: LibraryModel
    var player: PlayerModel
    var ui: UIState

    var body: some View {
        let query = ui.searchText
        let results = library.search(query)
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageTitle(title: "搜索「\(query)」",
                          subtitle: results.isEmpty ? nil : "\(results.tracks.count) 首歌 · \(results.jobs.count) 张歌单")
                if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .padding(.top, 40)
                }
                if !results.jobs.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle("歌单")
                        ScrollView(.horizontal) {
                            HStack(spacing: 16) {
                                ForEach(results.jobs) { job in
                                    PlaylistCard(job: job, query: query) { ui.go(.job(job.id), library: library) }
                                }
                            }
                        }
                        .scrollIndicators(.never)
                    }
                }
                if !results.tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle("歌曲")
                        TrackTable(items: results.tracks.map { TrackItem(track: $0) }, model: model, player: player, ui: ui,
                                   showAlbum: true, timeText: { formatTime(results.tracks[$0].start) }, highlight: query)
                    }
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 52)
            .padding(.bottom, Theme.playerBarHeight + 40)
        }
    }
}

/// 我喜欢的歌 / 最近播放。
struct SavedSongsPage: View {
    enum Kind { case favorites, recent }
    var kind: Kind
    var model: SonglineAppModel
    var library: LibraryModel
    var player: PlayerModel
    var ui: UIState

    private var saved: [SavedSong] { kind == .favorites ? model.store.favorites : model.store.recent }

    /// 收藏对应回能播的歌；原记录删掉的显示成灰色。
    private var items: [TrackItem] {
        saved.map { song in
            if let track = model.tracks(for: [song]).first { return TrackItem(track: track) }
            var track = Track(jobID: "missing-\(song.id)", index: 0, start: song.start, end: song.end, title: song.title,
                              artist: song.artist, albumTitle: song.albumTitle, coverURL: song.coverURL,
                              bvid: song.bvid, page: song.page)
            track.index = -1
            return TrackItem(track: track, unavailable: true)
        }
    }

    var body: some View {
        let items = items
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .bottom, spacing: 22) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: kind == .favorites
                                                 ? [Theme.accent, Theme.accent.mixed(with: .purple, amount: 0.4)]
                                                 : [Color.teal, Color.blue.mixed(with: .teal, amount: 0.4)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: kind == .favorites ? "heart.fill" : "clock.fill")
                            .font(.system(size: 54, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 150, height: 150)
                    .shadow(color: (kind == .favorites ? Theme.accent : .teal).opacity(0.35), radius: 18, y: 8)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(kind == .favorites ? "我喜欢的歌" : "最近播放").font(.system(size: 28, weight: .bold))
                        Text(kind == .favorites ? "来自所有直播回放 · \(saved.count) 首" : "最近播放的 \(saved.count) 首")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button {
                                player.play(items.filter { !$0.unavailable }.map(\.track))
                            } label: { Label("播放全部", systemImage: "play.fill") }
                                .buttonStyle(PrimaryButtonStyle())
                                .disabled(items.allSatisfy(\.unavailable))
                            if kind == .recent, !saved.isEmpty {
                                Button("清空") { withAnimation(Theme.Motion.standard) { model.store.clearRecent() } }
                                    .buttonStyle(SecondaryButtonStyle())
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(.top, 52)

                if saved.isEmpty {
                    ContentUnavailableView(
                        kind == .favorites ? "还没有收藏" : "还没有播放记录",
                        systemImage: kind == .favorites ? "heart" : "clock",
                        description: Text(kind == .favorites ? "悬停在歌曲上点 ♥，或在播放时按 ⌘D。" : "播放过的歌会出现在这里。")
                    )
                    .padding(.top, 30)
                } else {
                    TrackTable(items: items, model: model, player: player, ui: ui, showAlbum: true,
                               timeColumn: kind == .favorites ? "收藏于" : "播放于",
                               timeText: { relative(saved[$0].date) })
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.bottom, Theme.playerBarHeight + 40)
        }
    }

    private func relative(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 60 { return "刚刚" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}

struct PageTitle: View {
    var title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 28, weight: .bold)).lineLimit(1)
            if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
        }
    }
}

struct SectionTitle: View {
    var title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.system(size: 17, weight: .bold))
    }
}

/// 搜索结果里的歌单卡片。
private struct PlaylistCard: View {
    var job: Job
    var query: String
    var open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                Artwork(url: job.video?.coverURL, seed: job.id, size: 150, corner: 10)
                    .shadow(color: .black.opacity(hovering ? 0.2 : 0.08), radius: hovering ? 12 : 6, y: 4)
                    .scaleEffect(hovering ? 1.03 : 1)
                Text(highlighted(job.title, matching: query)).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                Text("\(job.video?.owner ?? "") · \(job.timeline.count) 首").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 150, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.Motion.standard) { hovering = h } }
    }
}
