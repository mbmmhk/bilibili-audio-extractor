import AppKit
import MediaPlayer
import Testing
@testable import SonglinePlayer

/// 回归测试：系统会在自己的后台线程上向我们要封面图。
/// 以前这个回调是在主线程环境里创建的，一被后台线程调用 App 就崩溃（点播放就崩）。
@MainActor
@Test func systemCanAskForArtworkFromAnyThread() async {
    let image = NSImage(size: NSSize(width: 4, height: 4))
    let artwork = NowPlayingCenter.makeArtwork(ImageBox(image: image))
    let got: Bool = await withCheckedContinuation { done in
        DispatchQueue.global().async {
            done.resume(returning: artwork.image(at: NSSize(width: 4, height: 4)) != nil)
        }
    }
    #expect(got)
}
