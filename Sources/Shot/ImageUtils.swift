import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import ShotCore

/// 画像まわりの小さな道具。
enum ImageUtils {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// RGBA 8bit のビットマップの描画先（左下原点）。
    static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: max(1, width),
            height: max(1, height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// 画素の並びに変換する（色の取得・定規・つなぎ合わせ用）。
    static func pixelBuffer(from image: CGImage) -> PixelBuffer? {
        let w = image.width, h = image.height
        let bytesPerRow = w * 4
        var data = [UInt8](repeating: 0, count: bytesPerRow * h)
        let ok: Bool = data.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return PixelBuffer(width: w, height: h, bytesPerRow: bytesPerRow, data: data)
    }

    /// 1画素の色（x, y は左上原点の画素）。
    static func color(in image: CGImage, x: Int, y: Int) -> RGBAColor? {
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let piece = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let buffer = pixelBuffer(from: piece)
        else { return nil }
        return buffer.color(0, 0)
    }

    /// 左上原点の画素の矩形で切り出す。
    static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let r = Geometry.integral(rect).intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        return image.cropping(to: r)
    }

    /// 透明な部分を単色や壁紙の上に重ねる。
    static func composite(_ image: CGImage, over background: CGImage?, color: RGBAColor?) -> CGImage? {
        guard let ctx = makeContext(width: image.width, height: image.height) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if let color {
            ctx.setFillColor(color.cgColor)
            ctx.fill(rect)
        }
        if let background {
            // 縦横比を保ったまま全体を覆う。
            let bw = CGFloat(background.width), bh = CGFloat(background.height)
            let scale = max(rect.width / bw, rect.height / bh)
            let size = CGSize(width: bw * scale, height: bh * scale)
            ctx.draw(background, in: CGRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
        }
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }

    static func load(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func load(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 画像ファイルの DPI から「1ポイントあたりの画素数」を読む。
    static func pixelsPerPoint(url: URL) -> CGFloat {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = props[kCGImagePropertyDPIWidth] as? Double, dpi > 0
        else { return 1 }
        return CGFloat(max(1, (dpi / 72).rounded()))
    }

    /// PNG / JPEG にする。DPI を書き込んで、Retina の画像を開いたとき元の大きさで表示されるようにする。
    static func encode(_ image: CGImage, format: ImageFormat, pixelsPerPoint: CGFloat, jpegQuality: Double = 0.9) -> Data? {
        let data = NSMutableData()
        let type = (format == .png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil) else { return nil }
        let dpi = 72 * Double(max(pixelsPerPoint, 1))
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        var source = image
        if format == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = jpegQuality
            // JPEG は透明を持てないので白で埋める。
            if let flat = composite(image, over: nil, color: .white) { source = flat }
        }
        CGImageDestinationAddImage(dest, source, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func nsImage(_ image: CGImage, pixelsPerPoint: CGFloat) -> NSImage {
        let s = max(pixelsPerPoint, 1)
        return NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / s, height: CGFloat(image.height) / s))
    }

    /// NSImage から CGImage（いちばん大きい表現）を取り出す。
    static func cgImage(from image: NSImage) -> CGImage? {
        var rect = CGRect(origin: .zero, size: image.size)
        if let best = image.representations.max(by: { $0.pixelsWide < $1.pixelsWide }), best.pixelsWide > 0 {
            rect.size = CGSize(width: best.pixelsWide, height: best.pixelsHigh)
            if let ctx = makeContext(width: best.pixelsWide, height: best.pixelsHigh) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                image.draw(in: rect)
                NSGraphicsContext.restoreGraphicsState()
                return ctx.makeImage()
            }
        }
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// 時計回りに90度まわした画像。
    static func rotateClockwise(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = makeContext(width: h, height: w) else { return nil }
        // 左下原点の座標で、元の画像を時計回りにまわして置く。
        ctx.translateBy(x: 0, y: CGFloat(w))
        ctx.rotate(by: -.pi / 2)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    static func resize(_ image: CGImage, factor: CGFloat) -> CGImage? {
        let w = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let h = max(1, Int((CGFloat(image.height) * factor).rounded()))
        guard let ctx = makeContext(width: w, height: h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// ドラッグで渡すための一時ファイル。
    static func temporaryFile(_ image: CGImage, pixelsPerPoint: CGFloat, name: String = "Shot") -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShotDrag", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(FilenameTemplate.sanitize(name)).appendingPathExtension("png")
        guard let data = encode(image, format: .png, pixelsPerPoint: pixelsPerPoint) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// ぼかし・モザイクの画像を、元の画像ごとに一度だけ作って使い回す。
final class EffectCache {
    private let context = CIContext(options: [.workingColorSpace: ImageUtils.sRGB])
    private var source: CGImage?
    private var cache: [String: CGImage] = [:]

    private func reset(for image: CGImage) {
        if source !== image {
            source = image
            cache.removeAll()
        }
    }

    func blurred(_ image: CGImage, radius: CGFloat) -> CGImage? {
        reset(for: image)
        let key = "blur\(Int(radius))"
        if let hit = cache[key] { return hit }
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let result = context.createCGImage(output, from: input.extent)
        else { return nil }
        cache[key] = result
        return result
    }

    func pixelated(_ image: CGImage, scale: CGFloat) -> CGImage? {
        reset(for: image)
        let key = "pix\(Int(scale))"
        if let hit = cache[key] { return hit }
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(scale, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let result = context.createCGImage(output, from: input.extent)
        else { return nil }
        cache[key] = result
        return result
    }
}
