import Foundation
import SonglineCore

/// 和 Python 后端打交道的全部操作。界面只认这个协议：
/// 运行时用 `HTTPSonglineService`，预览和测试用 `MockSonglineService`。
public protocol SonglineService: Sendable {
    /// 所有识别记录，最新的在前。
    func jobs() async throws -> [Job]
    func job(id: String) async throws -> Job
    /// 新建一个识别任务。`url` 可以是 B 站链接、BV 号或分享文字。
    func createJob(url: String, shazam: Bool) async throws -> Job
    func cancelJob(id: String) async throws -> Job
    func deleteJob(id: String) async throws
    /// 人工修正一首歌：改歌名、原唱、起止时间（传 nil 的保持不变）。只能改已经识别完的。
    /// 返回修改后的整条记录（改了时间会按开始时间重新排序）。
    func updateEntry(jobID: String, index: Int, title: String?, artist: String?, start: Double?, end: Double?) async throws -> Job
    /// 把一段从歌单里去掉（比如其实不是歌）。返回修改后的整条记录。
    func deleteEntry(jobID: String, index: Int) async throws -> Job
    /// 语音转写（歌词）。
    func transcript(id: String) async throws -> [Segment]
    /// 任务的实时进度：每次有变化就推送一次，任务结束后流也结束。
    func events(id: String) -> AsyncThrowingStream<Job, Error>
    /// 这场回放的音频地址（支持按范围读取，可以直接交给 AVPlayer）。
    func audioURL(id: String) -> URL
    /// 一个链接（视频、UP 主主页、合集、系列）属于谁、在哪个合集里，以及 UP 主有哪些合集和系列。
    func lookup(link: String) async throws -> LinkLookup
    /// 合集或系列里的一页视频（从 1 开始），新的在前。
    func videos(mid: Int, source: BiliSource, page: Int) async throws -> SourcePage
    /// 识别时让不让路，马上生效（正在识别的也一样）。
    func setYieldMode(_ mode: YieldMode) async throws
}

public enum SonglineAPIError: LocalizedError, Equatable {
    /// 后端返回了错误；`detail` 是它给的中文说明（如果有）。
    case http(status: Int, detail: String?)

    public var errorDescription: String? {
        switch self {
        case let .http(status, detail): detail ?? "服务出错（HTTP \(status)）"
        }
    }
}
