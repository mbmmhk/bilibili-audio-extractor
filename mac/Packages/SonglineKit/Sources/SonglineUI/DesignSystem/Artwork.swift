import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import SwiftUI

/// 封面图片：带内存缓存，并算出封面的主色（用来给歌单页、歌词页铺背景）。
@MainActor @Observable
final class ArtworkStore {
    static let shared = ArtworkStore()

    private(set) var images: [URL: NSImage] = [:]
    private(set) var colors: [URL: Color] = [:]
    /// 缩小并模糊过的封面，铺歌词页背景用（提前算好，比实时模糊省电，也更稳定）。
    private(set) var blurred: [URL: NSImage] = [:]
    @ObservationIgnored private var loading: Set<URL> = []

    func image(for url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let image = images[url] { return image }
        load(url)
        return nil
    }

    /// 封面主色；还没加载好时返回 nil。
    func color(for url: URL?) -> Color? {
        guard let url else { return nil }
        if let color = colors[url] { return color }
        load(url)
        return nil
    }

    func blurredImage(for url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let image = blurred[url] { return image }
        load(url)
        return nil
    }

    private func load(_ url: URL) {
        guard !loading.contains(url) else { return }
        loading.insert(url)
        Task {
            defer { loading.remove(url) }
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            // 解码、缩小、取色、模糊都放到后台做：在主线程做时，一页几十张封面陆续加载会让滚动一顿一顿的。
            guard let decoded = await Task.detached(priority: .utility, operation: { Self.decode(data) }).value else { return }
            images[url] = decoded.image
            colors[url] = decoded.color
            blurred[url] = decoded.blurred
        }
    }

    private struct Decoded: @unchecked Sendable {
        var image: NSImage
        var color: Color?
        var blurred: NSImage?
    }

    /// 封面最大显示约 340 点（2 倍屏 680 像素），按短边 720 像素缩小够用；B 站原图常有 1920×1080。
    /// 这里就把图解码好，免得第一次画的时候才在主线程解码。
    nonisolated private static func decode(_ data: Data) -> Decoded? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        let shortSide = 720.0
        let scale = min(1, shortSide / Double(min(width, height)))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((Double(max(width, height)) * scale).rounded()),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        return Decoded(image: image, color: dominantColor(of: image), blurred: blur(image))
    }

    nonisolated(unsafe) private static let context = CIContext()

    nonisolated static func blur(_ image: NSImage, radius: Double = 24) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // 先缩到 240 像素宽再模糊：背景本来就看不清细节，小图更快。
        let scale = 240 / Double(max(cg.width, 1))
        let input = CIImage(cgImage: cg).transformed(by: .init(scaleX: scale, y: scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(radius)
        guard let output = blur.outputImage?.cropped(to: input.extent),
              let result = context.createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
    }

    /// 缩成 12×12 取平均色，再挑最鲜艳的那些格子，避免整体发灰。
    nonisolated static func dominantColor(of image: NSImage) -> Color? {
        let side = 12
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        var pixels: [(r: CGFloat, g: CGFloat, b: CGFloat, s: CGFloat)] = []
        for x in 0..<side {
            for y in 0..<side {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                pixels.append((c.redComponent, c.greenComponent, c.blueComponent, c.saturationComponent))
            }
        }
        guard !pixels.isEmpty else { return nil }
        let vivid = pixels.sorted { $0.s > $1.s }.prefix(max(1, pixels.count / 3))
        let n = CGFloat(vivid.count)
        return Color(red: vivid.map(\.r).reduce(0, +) / n,
                     green: vivid.map(\.g).reduce(0, +) / n,
                     blue: vivid.map(\.b).reduce(0, +) / n)
    }
}

/// 封面视图。加载不出来时显示灰底音符。
struct Artwork: View {
    var url: URL?
    var seed: String = ""
    var size: CGFloat
    var corner: CGFloat = Theme.coverCorner

    var body: some View {
        ZStack {
            if let image = ArtworkStore.shared.image(for: url) {
                Image(nsImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                Placeholder(seed: seed, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.primary.opacity(0.06)))
        .animation(Theme.Motion.standard, value: ArtworkStore.shared.image(for: url) != nil)
    }

    struct Placeholder: View {
        var seed: String
        var size: CGFloat

        var body: some View {
            // 不能用 hashValue：它每次启动都不一样。
            // 中性灰底 + 浅色音符，和系统音乐 App 没封面时一样；不用随机彩色渐变。
            ZStack {
                Color.primary.opacity(0.07)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.32, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
