import Foundation

// 与 Python 后端（backend/src/songline/models.py）的 JSON 一一对应。
// 字段名用 Swift 风格，解码时自动从 snake_case 转换（见 SonglineJSON）。

/// 识别任务进行到哪一步。
public enum Stage: String, Codable, Sendable, CaseIterable {
    case queued, resolving, downloading, transcribing, matching, verifying, done, failed, cancelled
    /// 后端以后加了新阶段、这边还不认识时用它，不至于整条记录解析失败。
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Stage(rawValue: raw) ?? .unknown
    }

    public var isFinished: Bool { self == .done || self == .failed || self == .cancelled }
}

public struct JobOptions: Codable, Sendable, Hashable {
    public var shazam: Bool
    public init(shazam: Bool = true) { self.shazam = shazam }
}

public struct VideoPage: Codable, Sendable, Hashable {
    public var page: Int
    public var cid: Int
    public var title: String
    public var duration: Int

    public init(page: Int, cid: Int, title: String, duration: Int) {
        self.page = page
        self.cid = cid
        self.title = title
        self.duration = duration
    }
}

public struct VideoInfo: Codable, Sendable, Hashable {
    public var bvid: String
    public var aid: Int
    public var title: String
    public var owner: String
    public var cover: String
    public var duration: Int
    public var page: Int
    public var pages: [VideoPage]
    public var description: String

    public init(
        bvid: String, aid: Int = 0, title: String, owner: String, cover: String = "",
        duration: Int, page: Int = 1, pages: [VideoPage] = [], description: String = ""
    ) {
        self.bvid = bvid
        self.aid = aid
        self.title = title
        self.owner = owner
        self.cover = cover
        self.duration = duration
        self.page = page
        self.pages = pages
        self.description = description
    }

    public var coverURL: URL? { URL(string: cover) }
}

/// 一首歌（标题 + 原唱）。
public struct SongRef: Codable, Sendable, Hashable {
    public var title: String
    public var artist: String
    public var neteaseId: Int?

    public init(title: String, artist: String, neteaseId: Int? = nil) {
        self.title = title
        self.artist = artist
        self.neteaseId = neteaseId
    }
}

/// 时间线上的一段：通常是一首歌。
public struct TimelineEntry: Codable, Sendable, Hashable {
    public var start: Double
    public var end: Double
    /// nil = 检测到在唱歌，但没认出是哪首。
    public var song: SongRef?
    public var confidence: Double
    public var sources: [String]
    public var evidence: String
    public var alternatives: [SongRef]
    /// 用户亲手改过（歌名或时间）。改过的不再标「待确认」。
    public var edited: Bool
    /// 唱歌的声音和这场主播的声音有多像（余弦相似度，约 -1...1）。nil = 没核对过（旧记录、歌太少）。
    public var voice: Double?

    public init(
        start: Double, end: Double, song: SongRef?, confidence: Double = 1,
        sources: [String] = ["lyrics"], evidence: String = "", alternatives: [SongRef] = [], edited: Bool = false,
        voice: Double? = nil
    ) {
        self.start = start
        self.end = end
        self.song = song
        self.confidence = confidence
        self.sources = sources
        self.evidence = evidence
        self.alternatives = alternatives
        self.edited = edited
        self.voice = voice
    }

    private enum CodingKeys: String, CodingKey {
        case start, end, song, confidence, sources, evidence, alternatives, edited, voice
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        song = try c.decodeIfPresent(SongRef.self, forKey: .song)
        confidence = try c.decode(Double.self, forKey: .confidence)
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
        evidence = try c.decodeIfPresent(String.self, forKey: .evidence) ?? ""
        alternatives = try c.decodeIfPresent([SongRef].self, forKey: .alternatives) ?? []
        // 旧版后端没有这个字段。
        edited = try c.decodeIfPresent(Bool.self, forKey: .edited) ?? false
        voice = try c.decodeIfPresent(Double.self, forKey: .voice)
    }

    /// 要不要提醒用户确认：把握不大、而且没有人工改过。
    public var needsReview: Bool { !edited && song != nil && confidence < 0.6 }

    /// 低于它就提示「可能是放的歌」。和后端 voice.SUSPECT_BELOW 保持一致。
    public static let voiceSuspectBelow = 0.35

    /// 听起来不像主播本人在唱：可能是背景音乐、放的原唱或别人的翻唱。只是提示，确认过（改过）就不再提示。
    public var voiceSuspect: Bool { !edited && (voice.map { $0 < Self.voiceSuspectBelow } ?? false) }

    public var duration: Double { max(0, end - start) }
    public var title: String { song?.title ?? "未识别" }
    public var artist: String { song?.artist ?? "" }
}

/// 一句语音转写（歌词或聊天）。
public struct Segment: Codable, Sendable, Hashable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// 一次识别任务，也就是播放器里的一张「歌单」。
public struct Job: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var url: String
    public var options: JobOptions
    public var stage: Stage
    /// 整个任务的进度，0...1。
    public var progress: Double
    public var message: String
    /// 你在用电脑，后端特意放慢了识别（降到后台优先级，不让电脑卡）。只在识别歌词这一步有意义。
    public var slowed: Bool
    public var error: String?
    public var video: VideoInfo?
    public var timeline: [TimelineEntry]
    public var createdAt: Double
    public var updatedAt: Double

    public init(
        id: String, url: String, options: JobOptions = .init(), stage: Stage, progress: Double = 0,
        message: String = "", slowed: Bool = false, error: String? = nil, video: VideoInfo? = nil,
        timeline: [TimelineEntry] = [], createdAt: Double, updatedAt: Double? = nil
    ) {
        self.id = id
        self.url = url
        self.options = options
        self.stage = stage
        self.progress = progress
        self.message = message
        self.slowed = slowed
        self.error = error
        self.video = video
        self.timeline = timeline
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        options = try c.decode(JobOptions.self, forKey: .options)
        stage = try c.decode(Stage.self, forKey: .stage)
        progress = try c.decode(Double.self, forKey: .progress)
        message = try c.decode(String.self, forKey: .message)
        slowed = try c.decodeIfPresent(Bool.self, forKey: .slowed) ?? false  // 旧后端没有这个字段
        error = try c.decodeIfPresent(String.self, forKey: .error)
        video = try c.decodeIfPresent(VideoInfo.self, forKey: .video)
        timeline = try c.decode([TimelineEntry].self, forKey: .timeline)
        createdAt = try c.decode(Double.self, forKey: .createdAt)
        updatedAt = try c.decode(Double.self, forKey: .updatedAt)
    }

    /// 正在识别歌词，并且为了不让电脑卡特意放慢了。
    public var isSlowed: Bool { slowed && stage == .transcribing }
    public var isFinished: Bool { stage.isFinished }
    /// 失败或取消了（没有可用的歌单）。
    public var isBroken: Bool { stage == .failed || stage == .cancelled }
    public var title: String { video?.title ?? "解析中…" }
    public var createdDate: Date { Date(timeIntervalSince1970: createdAt) }
}

/// 和后端约定好的 JSON 编解码设置。
public enum SonglineJSON {
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }
}

/// 识别时让不让路（App 设置里的「识别时」）。存的值和后端 `/api/priority` 约定的一样。
public enum YieldMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// 你在用电脑时放慢、不让电脑卡；离开电脑 2 分钟后全速。
    case auto
    /// 一直放慢，电脑一直不卡。
    case always
    /// 一直全速，识别最快，但电脑会卡。
    case off

    public var id: String { rawValue }
}
