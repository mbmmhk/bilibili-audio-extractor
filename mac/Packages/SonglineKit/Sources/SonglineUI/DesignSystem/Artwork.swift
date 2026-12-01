import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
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
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else { return }
            images[url] = image
            colors[url] = Self.dominantColor(of: image)
            blurred[url] = Self.blur(image)
        }
    }

    static func blur(_ image: NSImage, radius: Double = 24) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // 先缩到 240 像素宽再模糊：背景本来就看不清细节，小图更快。
        let scale = 240 / Double(max(cg.width, 1))
        let input = CIImage(cgImage: cg).transformed(by: .init(scaleX: scale, y: scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(radius)
        guard let output = blur.outputImage?.cropped(to: input.extent),
              let result = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
    }

    /// 缩成 12×12 取平均色，再挑最鲜艳的那些格子，避免整体发灰。
    static func dominantColor(of image: NSImage) -> Color? {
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

/// 封面视图。加载不出来时显示由标题决定颜色的渐变 + 音符，同一张歌单每次颜色都一样。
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
            let hash = seed.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
            let hue = Double(hash % 360) / 360
            ZStack {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.95),
                                        Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.75)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.34, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}
