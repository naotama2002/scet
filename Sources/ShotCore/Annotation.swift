import Foundation
import CoreGraphics

/// 注釈の種類。
public enum AnnotationKind: String, Codable, CaseIterable, Sendable {
    case arrow
    case line
    case rectangle
    case oval
    case text
    case pen
    case highlighter
    case spotlight
    case step
    case magnifier
    case blur
    case pixelate
    /// 周りの色で塗りつぶして消す。
    case erase
    /// 重ねた画像（合成や比較用）。
    case image

    /// 画像そのものを加工する種類（ほかの注釈より先に描く）。
    public var isImageEffect: Bool {
        switch self {
        case .blur, .pixelate, .erase: return true
        default: return false
        }
    }

    /// 2点で決まる矩形を持つ種類。
    public var isBoxed: Bool {
        switch self {
        case .rectangle, .oval, .spotlight, .blur, .pixelate, .erase, .image, .highlighter: return true
        default: return false
        }
    }
}

/// 注釈ひとつ。座標はすべて元の画像の画素（左上が原点、下向きが +y）。
public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: AnnotationKind
    public var start: CGPoint
    public var end: CGPoint
    /// 矢印を曲げるときの制御点。nil ならまっすぐ。
    public var control: CGPoint?
    /// 手書き・蛍光ペン（なぞり）の点。
    public var points: [CGPoint]
    public var text: String
    public var color: RGBAColor
    public var lineWidth: Double
    public var fontSize: Double
    /// 四角・楕円・文字の塗りつぶし。
    public var filled: Bool
    /// 手書き風。
    public var handDrawn: Bool
    /// 番号（step）。
    public var number: Int
    /// 拡大鏡の倍率。
    public var magnification: Double
    /// 重ねた画像の PNG。
    public var imageData: Data?

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        start: CGPoint,
        end: CGPoint,
        control: CGPoint? = nil,
        points: [CGPoint] = [],
        text: String = "",
        color: RGBAColor = .red,
        lineWidth: Double = 4,
        fontSize: Double = 24,
        filled: Bool = false,
        handDrawn: Bool = false,
        number: Int = 0,
        magnification: Double = 2,
        imageData: Data? = nil
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.control = control
        self.points = points
        self.text = text
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.filled = filled
        self.handDrawn = handDrawn
        self.number = number
        self.magnification = magnification
        self.imageData = imageData
    }

    /// 2点から作る矩形。
    public var rect: CGRect {
        Geometry.rect(from: start, to: end)
    }

    /// なぞった線を含む外枠。
    public var bounds: CGRect {
        switch kind {
        case .pen:
            return Geometry.boundingBox(points).insetBy(dx: -lineWidth, dy: -lineWidth)
        case .highlighter where !points.isEmpty:
            return Geometry.boundingBox(points).insetBy(dx: -lineWidth * 3, dy: -lineWidth * 3)
        case .arrow, .line:
            var pts = [start, end]
            if let control { pts.append(control) }
            return Geometry.boundingBox(pts).insetBy(dx: -lineWidth * 3, dy: -lineWidth * 3)
        case .step:
            let r = fontSize
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .magnifier:
            let r = Geometry.distance(start, end)
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        default:
            return rect
        }
    }

    /// すべての座標を変換する（回転・拡大縮小用）。
    public func transformed(_ t: CGAffineTransform) -> Annotation {
        var a = self
        a.start = start.applying(t)
        a.end = end.applying(t)
        a.control = control?.applying(t)
        a.points = points.map { $0.applying(t) }
        let scale = sqrt(abs(t.a * t.d - t.b * t.c))
        if scale > 0, abs(scale - 1) > 1e-6 {
            a.lineWidth *= scale
            a.fontSize *= scale
        }
        return a
    }

    /// 平行移動。
    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        transformed(CGAffineTransform(translationX: dx, y: dy))
    }
}

/// 背景（Shottr の Backdrop）。
public struct Backdrop: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    /// 余白（元の画像の画素）。
    public var padding: Double = 64
    public var cornerRadius: Double = 12
    public var shadow: Bool = true
    /// グラデーションの番号（BackdropPresets）。
    public var preset: Int = 0

    public init() {}
}

public enum BackdropPresets {
    /// 2色のグラデーション（左上 → 右下）。
    public static let gradients: [(RGBAColor, RGBAColor)] = [
        (RGBAColor(r8: 0x66, g8: 0x7E, b8: 0xEA), RGBAColor(r8: 0x76, g8: 0x4B, b8: 0xA2)),
        (RGBAColor(r8: 0xF6, g8: 0xD3, b8: 0x65), RGBAColor(r8: 0xFD, g8: 0xA0, b8: 0x85)),
        (RGBAColor(r8: 0x84, g8: 0xFA, b8: 0xB0), RGBAColor(r8: 0x8F, g8: 0xD3, b8: 0xF4)),
        (RGBAColor(r8: 0xFF, g8: 0x9A, b8: 0x9E), RGBAColor(r8: 0xFA, g8: 0xD0, b8: 0xC4)),
        (RGBAColor(r8: 0x43, g8: 0x43, b8: 0x43), RGBAColor(r8: 0x00, g8: 0x00, b8: 0x00)),
        (RGBAColor(r8: 0xF5, g8: 0xF7, b8: 0xFA), RGBAColor(r8: 0xC3, g8: 0xCF, b8: 0xE2)),
    ]
}

/// 編集の状態のうち、画像以外の部分。保存して後から開き直せる。
public struct EditorState: Codable, Equatable, Sendable {
    public var annotations: [Annotation] = []
    /// 書き出す範囲（元の画像の画素）。画像より広げると合成用の余白になる。
    public var canvasRect: CGRect
    /// 画像の外側の色。nil なら透明。
    public var canvasFill: RGBAColor? = .white
    public var backdrop = Backdrop()
    /// 1ポイントあたりの画素数（Retina なら 2）。
    public var pixelsPerPoint: Double = 1

    public init(imageSize: CGSize, pixelsPerPoint: Double = 1) {
        canvasRect = CGRect(origin: .zero, size: imageSize)
        self.pixelsPerPoint = pixelsPerPoint
    }

    /// 番号の付け直し（作った順に 1, 2, 3 …）。
    public mutating func renumberSteps() {
        var n = 1
        for i in annotations.indices where annotations[i].kind == .step {
            annotations[i].number = n
            n += 1
        }
    }

    public var nextStepNumber: Int {
        annotations.filter { $0.kind == .step }.count + 1
    }

    /// 書き出す画像の大きさ（背景の余白を含む）。
    public var outputSize: CGSize {
        let pad = backdrop.enabled ? backdrop.padding * 2 : 0
        return CGSize(width: canvasRect.width + pad, height: canvasRect.height + pad)
    }

    /// 描く順番: 画像の加工 → スポットライト → そのほか（作った順）。
    public var drawingOrder: [Annotation] {
        let effects = annotations.filter { $0.kind.isImageEffect }
        let images = annotations.filter { $0.kind == .image }
        let rest = annotations.filter { !$0.kind.isImageEffect && $0.kind != .image && $0.kind != .spotlight }
        return images + effects + rest
    }

    public var spotlights: [Annotation] {
        annotations.filter { $0.kind == .spotlight }
    }

    /// 時計回りに90度まわす。imageSize は回す前の画像の大きさ。
    public mutating func rotateClockwise(imageSize: CGSize) {
        // (x, y) → (H - y, x)
        let t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: imageSize.height, ty: 0)
        annotations = annotations.map { $0.transformed(t) }
        canvasRect = canvasRect.applying(t).standardized
    }

    /// 拡大縮小。
    public mutating func scale(by factor: Double) {
        let t = CGAffineTransform(scaleX: factor, y: factor)
        annotations = annotations.map { $0.transformed(t) }
        canvasRect = canvasRect.applying(t).standardized
        backdrop.padding *= factor
        backdrop.cornerRadius *= factor
    }
}
