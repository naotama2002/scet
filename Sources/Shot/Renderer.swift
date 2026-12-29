import AppKit
import ShotCore

/// 重ねた画像（注釈）を、ID ごとに一度だけ読み込む。
final class AnnotationImageCache {
    private var cache: [UUID: CGImage] = [:]

    func image(for a: Annotation) -> CGImage? {
        if let hit = cache[a.id] { return hit }
        guard let data = a.imageData, let image = ImageUtils.load(data: data) else { return nil }
        cache[a.id] = image
        return image
    }
}

/// 画像と注釈を描く。画面の表示にも書き出しにも同じ処理を使う。
///
/// 描き先の座標は「元の画像の画素、左上原点、下向きが +y」。
enum Renderer {
    struct Context {
        var image: CGImage
        var state: EditorState
        var effects: EffectCache
        var images: AnnotationImageCache
        /// 編集中の文字など、描かない注釈。
        var hidden: UUID? = nil
    }

    // MARK: - 書き出し

    static func render(_ rc: Context) -> CGImage? {
        let state = rc.state
        let size = state.outputSize
        let w = max(1, Int(size.width.rounded(.up))), h = max(1, Int(size.height.rounded(.up)))
        guard let ctx = ImageUtils.makeContext(width: w, height: h) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let pad = state.backdrop.enabled ? CGFloat(state.backdrop.padding) : 0
        ctx.translateBy(x: pad - state.canvasRect.minX, y: pad - state.canvasRect.minY)
        ctx.interpolationQuality = .high
        drawDocument(rc, in: ctx, exporting: true)
        return ctx.makeImage()
    }

    /// 背景の余白を含めた、表示・書き出しする範囲。
    static func outerRect(_ state: EditorState) -> CGRect {
        let pad = state.backdrop.enabled ? CGFloat(state.backdrop.padding) : 0
        return state.canvasRect.insetBy(dx: -pad, dy: -pad)
    }

    static func drawDocument(_ rc: Context, in ctx: CGContext, exporting: Bool) {
        let state = rc.state
        let canvas = state.canvasRect
        ctx.saveGState()
        if state.backdrop.enabled {
            let outer = outerRect(state)
            let colors = BackdropPresets.gradients[min(max(state.backdrop.preset, 0), BackdropPresets.gradients.count - 1)]
            if let gradient = CGGradient(colorsSpace: ImageUtils.sRGB, colors: [colors.0.cgColor, colors.1.cgColor] as CFArray, locations: [0, 1]) {
                ctx.saveGState()
                ctx.clip(to: outer)
                ctx.drawLinearGradient(gradient, start: CGPoint(x: outer.minX, y: outer.minY), end: CGPoint(x: outer.maxX, y: outer.maxY), options: [])
                ctx.restoreGState()
            }
            let radius = min(CGFloat(state.backdrop.cornerRadius), canvas.width / 2, canvas.height / 2)
            let path = CGPath(roundedRect: canvas, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if state.backdrop.shadow {
                ctx.saveGState()
                let blur = CGFloat(state.backdrop.padding) * 0.45 * scaleOf(ctx)
                ctx.setShadow(offset: CGSize(width: 0, height: -blur * 0.3), blur: blur, color: NSColor.black.withAlphaComponent(0.45).cgColor)
                ctx.addPath(path)
                ctx.setFillColor((state.canvasFill ?? .white).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(path)
            ctx.clip()
        } else {
            ctx.clip(to: canvas)
        }
        if let fill = state.canvasFill {
            ctx.setFillColor(fill.cgColor)
            ctx.fill(canvas)
        }
        drawImage(rc.image, in: CGRect(x: 0, y: 0, width: rc.image.width, height: rc.image.height), ctx: ctx)

        let ordered = state.drawingOrder
        // 重ねた画像 → 画像の加工
        for a in ordered where a.kind == .image || a.kind.isImageEffect {
            if a.id != rc.hidden { draw(a, rc, ctx) }
        }
        drawSpotlights(state.spotlights.filter { $0.id != rc.hidden }, canvas: canvas, ctx: ctx)
        for a in ordered where a.kind != .image && !a.kind.isImageEffect {
            if a.id != rc.hidden { draw(a, rc, ctx) }
        }
        ctx.restoreGState()
    }

    /// 現在の拡大率（影のぼかしを表示の大きさに合わせる）。
    private static func scaleOf(_ ctx: CGContext) -> CGFloat {
        let t = ctx.ctm
        return max(0.05, sqrt(abs(t.a * t.d - t.b * t.c)))
    }

    static func drawImage(_ image: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private static func drawSpotlights(_ spots: [Annotation], canvas: CGRect, ctx: CGContext) {
        guard !spots.isEmpty else { return }
        let path = CGMutablePath()
        path.addRect(canvas.insetBy(dx: -1, dy: -1))
        for s in spots {
            let r = s.rect
            if s.filled {
                path.addEllipse(in: r)
            } else {
                let radius = min(r.width, r.height) * 0.08
                path.addRoundedRect(in: r, cornerWidth: radius, cornerHeight: radius)
            }
        }
        // 暗さは 1〜9（magnification に入れている）。いちばん暗いものに合わせる。
        let level = spots.map { min(max($0.magnification, 1), 9) }.max() ?? 5
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.1 + 0.08 * level).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    // MARK: - 注釈ひとつ

    static func draw(_ a: Annotation, _ rc: Context, _ ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let w = CGFloat(a.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(w)

        let pixelsPerPoint = CGFloat(rc.state.pixelsPerPoint)
        func softShadow() {
            ctx.setShadow(offset: .zero, blur: 2.5 * pixelsPerPoint * scaleOf(ctx) / max(pixelsPerPoint, 1), color: NSColor.black.withAlphaComponent(0.35).cgColor)
        }

        switch a.kind {
        case .arrow:
            softShadow()
            drawArrow(a, ctx)
        case .line:
            softShadow()
            var wobble = WobbleGenerator(seed: a.id)
            if a.handDrawn, a.control == nil {
                strokePolyline(wobble.wobblyLine(from: a.start, to: a.end, amount: w * 1.5), ctx)
            } else {
                ctx.move(to: a.start)
                if let c = a.control { ctx.addQuadCurve(to: a.end, control: c) } else { ctx.addLine(to: a.end) }
                ctx.strokePath()
            }
        case .rectangle:
            softShadow()
            let r = a.rect
            if a.handDrawn {
                var wobble = WobbleGenerator(seed: a.id)
                let amount = max(w * 1.5, 3)
                let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
                if a.filled {
                    ctx.setFillColor(a.color.withAlpha(0.85).cgColor)
                    ctx.fill(r)
                }
                for i in 0..<4 {
                    strokePolyline(wobble.wobblyLine(from: corners[i], to: corners[(i + 1) % 4], amount: amount), ctx)
                }
            } else if a.filled {
                let radius = min(w, r.width / 2, r.height / 2)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
            } else {
                let inner = r.insetBy(dx: w / 2, dy: w / 2)
                guard inner.width > 0, inner.height > 0 else { ctx.fill(r); return }
                let radius = min(w, inner.width / 2, inner.height / 2)
                ctx.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.strokePath()
            }
        case .oval:
            softShadow()
            let r = a.rect
            if a.handDrawn {
                var wobble = WobbleGenerator(seed: a.id)
                if a.filled {
                    ctx.setFillColor(a.color.withAlpha(0.85).cgColor)
                    ctx.fillEllipse(in: r)
                }
                strokePolyline(wobble.wobblyEllipse(in: r.insetBy(dx: w / 2, dy: w / 2), amount: max(w * 2, 4)), ctx)
            } else if a.filled {
                ctx.fillEllipse(in: r)
            } else {
                ctx.strokeEllipse(in: r.insetBy(dx: w / 2, dy: w / 2))
            }
        case .text:
            drawText(a, ctx)
        case .pen:
            softShadow()
            strokeSmooth(a.points, ctx)
        case .highlighter:
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(a.color.withAlpha(0.4).cgColor)
            ctx.fill(a.rect)
        case .spotlight:
            break   // まとめて描く
        case .step:
            drawStep(a, ctx)
        case .magnifier:
            drawMagnifier(a, rc, ctx)
        case .blur:
            let radius = max(6, 10 * pixelsPerPoint)
            if let blurred = rc.effects.blurred(rc.image, radius: radius) {
                ctx.clip(to: a.rect)
                drawImage(blurred, in: CGRect(x: 0, y: 0, width: rc.image.width, height: rc.image.height), ctx: ctx)
            }
        case .pixelate:
            let scale = max(6, 9 * pixelsPerPoint)
            if let pixelated = rc.effects.pixelated(rc.image, scale: scale) {
                ctx.clip(to: a.rect)
                ctx.interpolationQuality = .none
                drawImage(pixelated, in: CGRect(x: 0, y: 0, width: rc.image.width, height: rc.image.height), ctx: ctx)
            }
        case .erase:
            ctx.setFillColor(a.color.cgColor)
            ctx.fill(a.rect)
        case .image:
            if let image = rc.images.image(for: a) {
                drawImage(image, in: a.rect, ctx: ctx)
            }
        }
    }

    private static func strokePolyline(_ pts: [CGPoint], _ ctx: CGContext) {
        guard let first = pts.first else { return }
        ctx.move(to: first)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        ctx.strokePath()
    }

    /// 点の並びを、中点を通る2次曲線でなめらかにつなぐ。
    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 1 {
            path.addLine(to: first)
            return path
        }
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    private static func strokeSmooth(_ pts: [CGPoint], _ ctx: CGContext) {
        ctx.addPath(smoothPath(pts))
        ctx.strokePath()
    }

    private static func drawArrow(_ a: Annotation, _ ctx: CGContext) {
        let w = CGFloat(a.lineWidth)
        let length = Geometry.distance(a.start, a.end)
        guard length >= 1 else { return }
        let from = a.control ?? a.start
        let angle = atan2(a.end.y - from.y, a.end.x - from.x)
        let headLength = min(max(w * 3.6, 10), length * 0.6)
        let spread: CGFloat = 0.42

        if a.handDrawn {
            var wobble = WobbleGenerator(seed: a.id)
            if let c = a.control {
                let pts = (0...24).map { Geometry.quadPoint(a.start, c, a.end, t: CGFloat($0) / 24) }
                strokePolyline(pts, ctx)
            } else {
                strokePolyline(wobble.wobblyLine(from: a.start, to: a.end, amount: w * 1.2), ctx)
            }
            for side in [-1.0, 1.0] {
                let ang = angle + .pi + CGFloat(side) * (spread + 0.12 * wobble.next())
                let tip = CGPoint(x: a.end.x + cos(ang) * headLength * 1.1, y: a.end.y + sin(ang) * headLength * 1.1)
                strokePolyline(wobble.wobblyLine(from: a.end, to: tip, amount: w * 0.8), ctx)
            }
            return
        }

        // 線は矢じりの手前まで。
        let base = CGPoint(x: a.end.x - cos(angle) * headLength * 0.7, y: a.end.y - sin(angle) * headLength * 0.7)
        ctx.move(to: a.start)
        if let c = a.control {
            ctx.addQuadCurve(to: base, control: c)
        } else {
            ctx.addLine(to: base)
        }
        ctx.strokePath()
        let left = CGPoint(x: a.end.x + cos(angle + .pi - spread) * headLength, y: a.end.y + sin(angle + .pi - spread) * headLength)
        let right = CGPoint(x: a.end.x + cos(angle + .pi + spread) * headLength, y: a.end.y + sin(angle + .pi + spread) * headLength)
        ctx.move(to: a.end)
        ctx.addLine(to: left)
        ctx.addQuadCurve(to: right, control: CGPoint(x: (left.x + right.x) / 2 * 0.6 + base.x * 0.4, y: (left.y + right.y) / 2 * 0.6 + base.y * 0.4))
        ctx.closePath()
        ctx.fillPath()
    }

    // MARK: - 文字

    static func font(for a: Annotation) -> NSFont {
        let size = CGFloat(max(a.fontSize, 4))
        if a.handDrawn, let hand = NSFont(name: "Klee-Medium", size: size) ?? NSFont(name: "Bradley Hand", size: size) {
            return hand
        }
        return NSFont.systemFont(ofSize: size, weight: .semibold)
    }

    static func textPadding(_ a: Annotation) -> CGFloat {
        a.filled ? CGFloat(a.fontSize) * 0.35 : 0
    }

    static func attributedText(_ a: Annotation) -> NSAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [.font: font(for: a)]
        if a.filled {
            attrs[.foregroundColor] = a.color.contrastingTextColor.nsColor
        } else {
            attrs[.foregroundColor] = a.color.nsColor
            attrs[.strokeColor] = a.color.contrastingTextColor.withAlpha(0.9).nsColor
            attrs[.strokeWidth] = -3.0
        }
        let text = a.text.isEmpty ? " " : a.text
        return NSAttributedString(string: text, attributes: attrs)
    }

    /// 文字の注釈の大きさ（背景の余白を含む）。
    static func textSize(_ a: Annotation) -> CGSize {
        let s = attributedText(a)
        let r = s.boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let pad = textPadding(a)
        return CGSize(width: ceil(r.width) + pad * 2 + 2, height: ceil(r.height) + pad * 2)
    }

    private static func drawText(_ a: Annotation, _ ctx: CGContext) {
        let size = textSize(a)
        let box = CGRect(origin: a.start, size: size)
        if a.filled {
            let radius = CGFloat(a.fontSize) * 0.3
            ctx.setShadow(offset: .zero, blur: 3 * scaleOf(ctx), color: NSColor.black.withAlphaComponent(0.3).cgColor)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(a.color.cgColor)
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        }
        let pad = textPadding(a)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attributedText(a).draw(with: CGRect(x: box.minX + pad + 1, y: box.minY + pad, width: size.width, height: size.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - 番号・拡大鏡

    static func stepRadius(_ a: Annotation) -> CGFloat {
        CGFloat(a.fontSize) * 0.8
    }

    private static func drawStep(_ a: Annotation, _ ctx: CGContext) {
        let r = stepRadius(a)
        let circle = CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2)
        ctx.setShadow(offset: .zero, blur: 3 * scaleOf(ctx), color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(a.color.contrastingTextColor.withAlpha(0.9).cgColor)
        ctx.setLineWidth(max(1, r * 0.1))
        ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.05, dy: r * 0.05))

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: r * 1.05, weight: .bold),
            .foregroundColor: a.color.contrastingTextColor.nsColor,
        ]
        let s = NSAttributedString(string: "\(a.number)", attributes: attrs)
        let size = s.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        s.draw(at: CGPoint(x: a.start.x - size.width / 2, y: a.start.y - size.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawMagnifier(_ a: Annotation, _ rc: Context, _ ctx: CGContext) {
        let radius = Geometry.distance(a.start, a.end)
        guard radius > 2 else { return }
        let circle = CGRect(x: a.start.x - radius, y: a.start.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 6 * scaleOf(ctx), color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addEllipse(in: circle)
        ctx.clip()
        let m = CGFloat(max(a.magnification, 1))
        ctx.translateBy(x: a.start.x, y: a.start.y)
        ctx.scaleBy(x: m, y: m)
        ctx.translateBy(x: -a.start.x, y: -a.start.y)
        ctx.interpolationQuality = .none
        drawImage(rc.image, in: CGRect(x: 0, y: 0, width: rc.image.width, height: rc.image.height), ctx: ctx)
        ctx.restoreGState()

        let w = CGFloat(a.lineWidth)
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setLineWidth(w)
        ctx.strokeEllipse(in: circle.insetBy(dx: w / 2, dy: w / 2))
    }
}
