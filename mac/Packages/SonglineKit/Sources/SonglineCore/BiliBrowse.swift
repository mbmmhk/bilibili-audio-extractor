import Foundation

// 浏览 UP 主的合集 / 系列，挑回放批量识别。与 backend/src/songline/models.py 的同名模型一一对应。

/// B 站 UP 主。
public struct BiliOwner: Codable, Sendable, Hashable {
    public var mid: Int
    public var name: String
    public var face: String

    public init(mid: Int, name: String, face: String = "") {
        self.mid = mid
        self.name = name
        self.face = face
    }

    public var faceURL: URL? { URL(string: face) }
}

/// UP 主的一个合集（season）或系列（series）。
public struct BiliSource: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case season, series }

    public var kind: Kind
    public var id: Int
    public var title: String
    public var total: Int
    public var cover: String
    /// 合集里的任意一个视频（后端用它读整个合集）。系列没有。
    public var sampleBvid: String?

    public init(kind: Kind, id: Int, title: String, total: Int, cover: String = "", sampleBvid: String? = nil) {
        self.kind = kind
        self.id = id
        self.title = title
        self.total = total
        self.cover = cover
        self.sampleBvid = sampleBvid
    }

    /// 「合集」或「系列」。
    public var kindName: String { kind == .season ? "合集" : "系列" }
    public var key: String { "\(kind.rawValue):\(id)" }
}

/// B 站上的一个视频（不一定识别过）。
public struct RemoteVideo: Codable, Sendable, Hashable, Identifiable {
    public var bvid: String
    public var title: String
    /// 发布时间（Unix 秒）。
    public var pubdate: Int
    /// 时长（秒）。
    public var duration: Int
    public var cover: String

    public init(bvid: String, title: String, pubdate: Int, duration: Int, cover: String = "") {
        self.bvid = bvid
        self.title = title
        self.pubdate = pubdate
        self.duration = duration
        self.cover = cover
    }

    public var id: String { bvid }
    public var date: Date { Date(timeIntervalSince1970: TimeInterval(pubdate)) }
    public var coverURL: URL? { URL(string: cover) }
    public var url: String { "https://www.bilibili.com/video/\(bvid)" }
}

/// 一个链接指向什么：视频（以及它在哪个合集里）、UP 主主页、合集或系列。
public struct LinkLookup: Codable, Sendable, Hashable {
    public var owner: BiliOwner?
    public var video: RemoteVideo?
    /// 视频所在的合集，或者链接本身指向的合集 / 系列。
    public var source: BiliSource?
    /// UP 主所有的合集和系列。
    public var sources: [BiliSource]

    public init(owner: BiliOwner? = nil, video: RemoteVideo? = nil, source: BiliSource? = nil, sources: [BiliSource] = []) {
        self.owner = owner
        self.video = video
        self.source = source
        self.sources = sources
    }

    /// 有没有可以浏览的东西（合集 / 系列）。
    public var canBrowse: Bool { owner != nil && (source != nil || !sources.isEmpty) }
}

/// 合集或系列里的一页视频，新的在前。
public struct SourcePage: Codable, Sendable, Hashable {
    public var videos: [RemoteVideo]
    public var page: Int
    public var total: Int
    public var hasMore: Bool

    public init(videos: [RemoteVideo], page: Int, total: Int, hasMore: Bool) {
        self.videos = videos
        self.page = page
        self.total = total
        self.hasMore = hasMore
    }
}

/// 识别要花多少时间、占多少空间（按实测：转写约每小时音频 2 分钟，加上下载；音频约每小时 75 MB）。
public enum RecognitionEstimate {
    public static func minutes(forAudioSeconds seconds: Int) -> Int {
        max(1, Int((Double(seconds) / 3600 * 3.5).rounded()))
    }

    public static func megabytes(forAudioSeconds seconds: Int) -> Int {
        Int((Double(seconds) / 3600 * 75).rounded())
    }
}
