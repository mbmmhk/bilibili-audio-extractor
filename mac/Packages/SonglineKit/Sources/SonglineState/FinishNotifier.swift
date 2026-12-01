import Foundation
import SonglineCore
import UserNotifications

/// 一场回放识别完时发一条系统通知。App 在前台时系统默认不弹（侧边栏会标「新」），切到别处时才看得到。
enum FinishNotifier {
    /// 通知文字。`remaining`：队列里还有几场没识别完。
    static func content(for job: Job, remaining: Int) -> (title: String, body: String) {
        let title = "\(job.video?.title ?? "回放")识别完成"
        let songs = job.timeline.isEmpty ? "没有识别出歌。" : "识别出 \(job.timeline.count) 首。"
        let rest = remaining > 0 ? "还有 \(remaining) 场在排队。" : "队列里的回放都识别完了。"
        return (title, songs + rest)
    }

    /// 发通知（第一次会请系统授权）。系统回调不经过主线程，所以这里不碰界面状态。
    nonisolated static func post(title: String, body: String, id: String) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "finished-\(id)", content: content, trigger: nil))
    }
}
