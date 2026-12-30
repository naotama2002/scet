import AppKit
import ShotCore

/// 編集画面の真ん中。画像と注釈を表示し、マウスとキーで描く。
final class CanvasView: NSView, NSTextFieldDelegate {
    let document: EditorDocument
    weak var controller: EditorWindowController?
    var settings: () -> ShotSettings = { ShotSettings() }

    // 表示
    private(set) var zoom: CGFloat = 1
    /// 表示する範囲の左上が、ビューのどこに来るか。
    private var origin: CGPoint = .zero
    private var fitMode = true

    // 操作の途中
    private enum Interaction {
        case none
        case drawing(Annotation)
        case moving(original: Annotation, start: CGPoint)
        case handle(original: Annotation, index: Int)
        case region(anchor: CGPoint)
        case measuring(anchor: CGPoint, current: CGPoint)
        case colorArea(anchor: CGPoint, current: CGPoint)
        case panning(start: CGPoint, origin: CGPoint)
    }

    private var interaction: Interaction = .none
    private var hover: CGPoint?
    private var spaceHeld = false
    private var tracking: NSTrackingArea?
    private var textField: NSTextField?
    private var editingID: UUID?
    private var editingIsNew = false

    init(document: EditorDocument) {
        self.document = document
        super.init(frame: .zero)
        wantsLayer = true
        // macOS 14 からビューは既定で枠の外にも描けるので、拡大したとき道具の欄に重ならないよう切り取る。
        clipsToBounds = true
        layer?.masksToBounds = true
        document.onChange = { [weak self] in self?.needsDisplay = true }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .cursorUpdate], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if fitMode { fit() }
    }

    // MARK: - 座標

    private var outer: CGRect { Renderer.outerRect(document.state) }

    func toDoc(_ p: CGPoint) -> CGPoint {
        CGPoint(x: outer.minX + (p.x - origin.x) / zoom, y: outer.minY + (p.y - origin.y) / zoom)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + (p.x - outer.minX) * zoom, y: origin.y + (p.y - outer.minY) * zoom)
    }

    func toView(_ r: CGRect) -> CGRect {
        Geometry.rect(from: toView(r.origin), to: toView(CGPoint(x: r.maxX, y: r.maxY)))
    }

    private func eventPoint(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    // MARK: - 拡大縮小

    func fit() {
        fitMode = true
        let o = outer
        guard o.width > 0, o.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let avail = bounds.insetBy(dx: 24, dy: 24)
        let fitZoom = min(avail.width / o.width, avail.height / o.height)
        zoom = max(0.02, min(fitZoom, 1 / document.pixelsPerPoint))
        centerContent()
        updateStatus()
        needsDisplay = true
    }

    func actualSize() {
        setZoom(1 / document.pixelsPerPoint, around: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func zoomIn() { setZoom(zoom * 1.25, around: CGPoint(x: bounds.midX, y: bounds.midY)) }
    func zoomOut() { setZoom(zoom / 1.25, around: CGPoint(x: bounds.midX, y: bounds.midY)) }

    func setZoom(_ newZoom: CGFloat, around viewPoint: CGPoint) {
        let z = min(max(newZoom, 0.02), 40)
        let docPoint = toDoc(viewPoint)
        zoom = z
        fitMode = false
        origin = CGPoint(x: viewPoint.x - (docPoint.x - outer.minX) * z, y: viewPoint.y - (docPoint.y - outer.minY) * z)
        updateStatus()
        needsDisplay = true
        reposition()
    }

    private func centerContent() {
        let o = outer
        origin = CGPoint(x: (bounds.width - o.width * zoom) / 2, y: (bounds.height - o.height * zoom) / 2)
        reposition()
    }

    /// 範囲が変わったとき（切り抜き・合成・背景）に呼ぶ。
    func contentChanged() {
        if fitMode { fit() } else { needsDisplay = true }
    }

    private func updateStatus() {
        let percent = Int((zoom * document.pixelsPerPoint * 100).rounded())
        let o = outer
        let size = SizeText.string(widthPixels: o.width, heightPixels: o.height, pixelsPerPoint: document.pixelsPerPoint, unit: settings().sizeUnit)
        document.statusText = "\(size)　\(percent)%"
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()

        let o = outer
        let contentRect = toView(o)
        drawCheckerboard(contentRect, ctx: ctx)

        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -o.minX, y: -o.minY)
        ctx.interpolationQuality = zoom * document.pixelsPerPoint >= 2 ? .none : .high
        var rc = document.renderContext
        rc.hidden = editingID
        if case .drawing(let draft) = interaction {
            rc.state.annotations.append(draft)
        }
        Renderer.drawDocument(rc, in: ctx, exporting: false)
        ctx.restoreGState()

        drawGuides(ctx)
        drawSelection(ctx)
        drawRegion(ctx)
        drawMeasurements(ctx)
        drawColorHover(ctx)
    }

    private func drawCheckerboard(_ r: CGRect, ctx: CGContext) {
        guard document.state.canvasFill == nil || document.state.backdrop.enabled else { return }
        ctx.saveGState()
        ctx.clip(to: r)
        NSColor.white.setFill()
        r.fill()
        NSColor(white: 0.85, alpha: 1).setFill()
        let s: CGFloat = 8
        var y = r.minY
        var row = 0
        while y < r.maxY {
            var x = r.minX + (row % 2 == 0 ? 0 : s)
            while x < r.maxX {
                CGRect(x: x, y: y, width: s, height: s).fill()
                x += s * 2
            }
            y += s
            row += 1
        }
        ctx.restoreGState()
    }

    private func drawGuides(_ ctx: CGContext) {
        guard !document.guides.isEmpty else { return }
        let o = toView(outer)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemCyan.cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [5, 3])
        for g in document.guides {
            let v = toView(g)
            ctx.move(to: CGPoint(x: o.minX, y: v.y)); ctx.addLine(to: CGPoint(x: o.maxX, y: v.y))
            ctx.move(to: CGPoint(x: v.x, y: o.minY)); ctx.addLine(to: CGPoint(x: v.x, y: o.maxY))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSelection(_ ctx: CGContext) {
        guard let a = document.selected, a.id != editingID else { return }
        let box = toView(a.bounds).insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        if a.kind == .arrow || a.kind == .line {
            // 線は外枠ではなく両端の点だけ。
        } else {
            ctx.stroke(box)
        }
        ctx.setLineDash(phase: 0, lengths: [])
        for h in handles(for: a) {
            let v = toView(h)
            let r = CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: r)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: r)
        }
        ctx.restoreGState()
    }

    private func drawRegion(_ ctx: CGContext) {
        guard let region = document.region else { return }
        let v = toView(region)
        let o = toView(outer)
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        let path = CGMutablePath()
        path.addRect(o)
        path.addRect(v)
        ctx.addPath(path)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.stroke(v)
        ctx.restoreGState()
        drawLabel(SizeText.string(widthPixels: region.width, heightPixels: region.height, pixelsPerPoint: document.pixelsPerPoint, unit: settings().sizeUnit), at: CGPoint(x: v.minX, y: v.maxY + 6), ctx: ctx)
    }

    private func drawMeasurements(_ ctx: CGContext) {
        let unit = settings().sizeUnit
        let ppp = document.pixelsPerPoint
        if case .measuring(let a, let b) = interaction {
            let r = Geometry.rect(from: a, to: b)
            let v = toView(r)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemPink.cgColor)
            ctx.setFillColor(NSColor.systemPink.withAlphaComponent(0.12).cgColor)
            ctx.fill(v)
            ctx.setLineWidth(1)
            ctx.stroke(v)
            ctx.restoreGState()
            drawLabel(SizeText.string(widthPixels: r.width, heightPixels: r.height, pixelsPerPoint: ppp, unit: unit), at: CGPoint(x: v.maxX + 6, y: v.maxY + 6), ctx: ctx)
            return
        }
        guard document.tool == .ruler, let p = hover, let buffer = document.pixelBuffer,
              let e = EdgeFinder.extents(in: buffer, x: Int(p.x), y: Int(p.y)) else { return }
        let px = CGFloat(Int(p.x)), py = CGFloat(Int(p.y))
        let left = toView(CGPoint(x: px - CGFloat(e.left), y: py + 0.5))
        let right = toView(CGPoint(x: px + CGFloat(e.right) + 1, y: py + 0.5))
        let top = toView(CGPoint(x: px + 0.5, y: py - CGFloat(e.up)))
        let bottom = toView(CGPoint(x: px + 0.5, y: py + CGFloat(e.down) + 1))
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemPink.cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: left); ctx.addLine(to: right)
        ctx.move(to: top); ctx.addLine(to: bottom)
        for (a, b) in [(left, CGVector(dx: 0, dy: 4)), (right, CGVector(dx: 0, dy: 4)), (top, CGVector(dx: 4, dy: 0)), (bottom, CGVector(dx: 4, dy: 0))] {
            ctx.move(to: CGPoint(x: a.x - b.dx, y: a.y - b.dy)); ctx.addLine(to: CGPoint(x: a.x + b.dx, y: a.y + b.dy))
        }
        ctx.strokePath()
        ctx.restoreGState()
        let w = SizeText.length(CGFloat(e.width), pixelsPerPoint: ppp, unit: unit)
        let h = SizeText.length(CGFloat(e.height), pixelsPerPoint: ppp, unit: unit)
        drawLabel("\(w) × \(h)", at: CGPoint(x: toView(p).x + 10, y: toView(p).y + 10), ctx: ctx)
    }

    private func drawColorHover(_ ctx: CGContext) {
        if case .colorArea(let a, let b) = interaction {
            let v = toView(Geometry.rect(from: a, to: b))
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(v)
            ctx.restoreGState()
            return
        }
        guard document.tool == .color, let p = hover, let buffer = document.pixelBuffer,
              let c = buffer.color(Int(p.x), Int(p.y)) else { return }
        let v = toView(p)
        let swatch = CGRect(x: v.x + 14, y: v.y + 14, width: 28, height: 28)
        ctx.saveGState()
        ctx.setFillColor(c.cgColor)
        ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.fill(swatch)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.stroke(swatch)
        drawLabel(ColorMath.string(c, format: settings().colorFormat), at: CGPoint(x: swatch.maxX + 6, y: swatch.minY + 4), ctx: ctx)
    }

    private func drawLabel(_ text: String, at p: CGPoint, ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        var box = CGRect(x: p.x, y: p.y, width: size.width + 10, height: size.height + 4)
        box.origin.x = min(max(box.minX, 2), bounds.width - box.width - 2)
        box.origin.y = min(max(box.minY, 2), bounds.height - box.height - 2)
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
        s.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2))
    }

    // MARK: - 当たり判定

    /// 選んだ注釈のつまみ（文書の座標）。
    private func handles(for a: Annotation) -> [CGPoint] {
        switch a.kind {
        case .arrow, .line:
            return [a.start, a.end, Geometry.curveMidpoint(a.start, a.control, a.end)]
        case .magnifier:
            return [a.end]
        case .text, .step, .pen:
            return []
        default:
            let r = a.rect
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
        }
    }

    private func handleIndex(at viewPoint: CGPoint) -> Int? {
        guard let a = document.selected else { return nil }
        return handles(for: a).firstIndex { Geometry.distance(toView($0), viewPoint) <= 8 }
    }

    private func hitTest(doc p: CGPoint) -> Annotation? {
        let tolerance = 6 / zoom
        for a in document.state.annotations.reversed() {
            switch a.kind {
            case .arrow, .line:
                let pts: [CGPoint]
                if let c = a.control {
                    pts = (0...20).map { Geometry.quadPoint(a.start, c, a.end, t: CGFloat($0) / 20) }
                } else {
                    pts = [a.start, a.end]
                }
                for i in 0..<(pts.count - 1) where Geometry.distance(from: p, toSegment: pts[i], pts[i + 1]) <= CGFloat(a.lineWidth) / 2 + tolerance {
                    return a
                }
            case .pen:
                let pts = a.points
                if pts.count == 1, Geometry.distance(p, pts[0]) <= CGFloat(a.lineWidth) + tolerance { return a }
                for i in 0..<max(0, pts.count - 1) where Geometry.distance(from: p, toSegment: pts[i], pts[i + 1]) <= CGFloat(a.lineWidth) / 2 + tolerance {
                    return a
                }
            case .rectangle, .oval:
                let r = a.rect
                if a.filled {
                    if r.insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return a }
                } else {
                    let outerBox = r.insetBy(dx: -tolerance, dy: -tolerance)
                    let innerBox = r.insetBy(dx: CGFloat(a.lineWidth) + tolerance, dy: CGFloat(a.lineWidth) + tolerance)
                    if outerBox.contains(p) && (innerBox.isNull || innerBox.width <= 0 || !innerBox.contains(p)) { return a }
                }
            case .step:
                if Geometry.distance(p, a.start) <= Renderer.stepRadius(a) + tolerance { return a }
            case .magnifier:
                if Geometry.distance(p, a.start) <= Geometry.distance(a.start, a.end) { return a }
            default:
                if a.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return a }
            }
        }
        return nil
    }

    // MARK: - マウス

    override func cursorUpdate(with event: NSEvent) {
        updateCursor()
    }

    private func updateCursor() {
        if spaceHeld {
            NSCursor.openHand.set()
            return
        }
        switch document.tool {
        case .select: NSCursor.arrow.set()
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        hover = toDoc(eventPoint(event))
        updateCursor()
        if document.tool == .ruler || document.tool == .color {
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        finishTextEditing()
        window?.makeFirstResponder(self)
        let v = eventPoint(event)
        let p = toDoc(v)
        if spaceHeld {
            interaction = .panning(start: v, origin: origin)
            NSCursor.closedHand.set()
            return
        }
        let shift = event.modifierFlags.contains(.shift)

        // どの道具でも、選んでいる注釈のつまみは動かせる。
        if let index = handleIndex(at: v), let a = document.selected {
            document.checkpoint()
            interaction = .handle(original: a, index: index)
            return
        }

        switch document.tool {
        case .select:
            if let a = hitTest(doc: p) {
                if event.clickCount >= 2, a.kind == .text {
                    beginTextEditing(a, isNew: false)
                    return
                }
                document.selectedID = a.id
                document.region = nil
                document.checkpoint()
                interaction = .moving(original: a, start: p)
            } else {
                document.selectedID = nil
                document.region = nil
                interaction = .region(anchor: clampToCanvas(p))
            }
        case .text:
            if let a = hitTest(doc: p), a.kind == .text {
                document.selectedID = a.id
                beginTextEditing(a, isNew: false)
                return
            }
            var a = document.makeAnnotation(kind: .text, at: p)
            let size = Renderer.textSize(a)
            a.start = CGPoint(x: p.x, y: p.y - size.height / 2)
            a.end = CGPoint(x: a.start.x + size.width, y: a.start.y + size.height)
            document.add(a)
            beginTextEditing(a, isNew: true)
        case .step:
            if let a = hitTest(doc: p), a.kind == .step {
                document.selectedID = a.id
                document.checkpoint()
                interaction = .moving(original: a, start: p)
                return
            }
            let a = document.makeAnnotation(kind: .step, at: p)
            document.add(a)
        case .ruler:
            interaction = .measuring(anchor: p, current: p)
        case .color:
            if shift {
                pickColor(at: p, asSecond: true)
            } else {
                interaction = .colorArea(anchor: p, current: p)
            }
        default:
            // 描く道具でも、既存の注釈をクリックしたら選んで動かす。
            if let a = hitTest(doc: p), a.id == document.selectedID {
                document.checkpoint()
                interaction = .moving(original: a, start: p)
                return
            }
            guard let kind = document.tool.annotationKind else { return }
            document.selectedID = nil
            var a = document.makeAnnotation(kind: kind, at: p)
            if kind == .pen { a.points = [p] }
            interaction = .drawing(a)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let v = eventPoint(event)
        let p = toDoc(v)
        let shift = event.modifierFlags.contains(.shift)
        hover = p
        switch interaction {
        case .none:
            break
        case .panning(let start, let o):
            origin = CGPoint(x: o.x + v.x - start.x, y: o.y + v.y - start.y)
            fitMode = false
            reposition()
        case .drawing(var a):
            if a.kind == .pen {
                a.points.append(p)
            } else {
                a.end = constrained(p, from: a.start, kind: a.kind, shift: shift)
            }
            interaction = .drawing(a)
        case .moving(let original, let start):
            var moved = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            if shift {
                // ⇧ で縦か横だけ。
                let dx = p.x - start.x, dy = p.y - start.y
                moved = abs(dx) > abs(dy) ? original.offsetBy(dx: dx, dy: 0) : original.offsetBy(dx: 0, dy: dy)
            }
            replaceSilently(moved)
        case .handle(let original, let index):
            replaceSilently(dragHandle(original, index: index, to: p, shift: shift))
        case .region(let anchor):
            let q = clampToCanvas(p)
            let r = shift ? Geometry.squareRect(from: anchor, to: q) : Geometry.rect(from: anchor, to: q)
            document.region = Geometry.integral(r)
        case .measuring(let anchor, _):
            interaction = .measuring(anchor: anchor, current: p)
        case .colorArea(let anchor, _):
            interaction = .colorArea(anchor: anchor, current: p)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = toDoc(eventPoint(event))
        let current = interaction
        interaction = .none
        switch current {
        case .drawing(var a):
            if a.kind == .pen {
                a.points = Geometry.simplify(a.points, tolerance: 0.6 / zoom)
                if a.points.count == 1 { a.points.append(a.points[0]) }
                document.add(a)
            } else {
                let size = Geometry.distance(a.start, a.end)
                guard size >= 3 / zoom else { break }
                document.add(a)
            }
        case .region:
            if let r = document.region, r.width < 2 || r.height < 2 {
                document.region = nil
            }
        case .measuring(let anchor, let end):
            if Geometry.distance(anchor, end) < 2 / zoom {
                document.toggleGuide(at: p)
            }
        case .colorArea(let anchor, let end):
            let r = Geometry.integral(Geometry.rect(from: anchor, to: end))
            if r.width < 2 || r.height < 2 {
                pickColor(at: p, asSecond: false)
            } else if let buffer = document.pixelBuffer,
                      let c = buffer.averageColor(x: Int(r.minX), y: Int(r.minY), width: Int(r.width), height: Int(r.height)) {
                controller?.colorPicked(c, asSecond: false, averaged: true)
            }
        case .moving(let original, _), .handle(let original, _):
            // 動かなかったときは履歴を残さない。
            if document.selected == original {
                document.dropLastCheckpoint()
            }
        case .panning:
            updateCursor()
        case .none:
            break
        }
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
            let factor = pow(1.01, event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8))
            setZoom(zoom * factor, around: eventPoint(event))
            return
        }
        origin.x += event.scrollingDeltaX * (event.hasPreciseScrollingDeltas ? 1 : 10)
        origin.y += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
        fitMode = false
        reposition()
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), around: eventPoint(event))
    }

    private func clampToCanvas(_ p: CGPoint) -> CGPoint {
        let c = document.state.canvasRect
        return CGPoint(x: min(max(p.x, c.minX), c.maxX), y: min(max(p.y, c.minY), c.maxY))
    }

    /// ⇧ を押しているときの形の制限。
    private func constrained(_ p: CGPoint, from start: CGPoint, kind: AnnotationKind, shift: Bool) -> CGPoint {
        guard shift else { return p }
        switch kind {
        case .arrow, .line:
            let dx = p.x - start.x, dy = p.y - start.y
            let length = hypot(dx, dy)
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        case .magnifier, .pen, .step, .text:
            return p
        default:
            let r = Geometry.squareRect(from: start, to: p)
            return CGPoint(x: r.minX == start.x ? r.maxX : r.minX, y: r.minY == start.y ? r.maxY : r.minY)
        }
    }

    private func dragHandle(_ a: Annotation, index: Int, to p: CGPoint, shift: Bool) -> Annotation {
        var b = a
        switch a.kind {
        case .arrow, .line:
            switch index {
            case 0: b.start = constrained(p, from: a.end, kind: a.kind, shift: shift)
            case 1: b.end = constrained(p, from: a.start, kind: a.kind, shift: shift)
            default:
                // 真ん中のつまみを動かすと曲がる。まっすぐに近ければまっすぐに戻す。
                let straight = CGPoint(x: (a.start.x + a.end.x) / 2, y: (a.start.y + a.end.y) / 2)
                b.control = Geometry.distance(p, straight) < 4 / zoom ? nil : Geometry.controlPoint(passingThrough: p, from: a.start, to: a.end)
            }
        case .magnifier:
            b.end = p
        default:
            let r = a.rect
            var corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
            let opposite = corners[3 - index]
            corners[index] = shift && a.kind != .image ? constrained(p, from: opposite, kind: a.kind, shift: true) : p
            if a.kind == .image && !shift {
                // 画像は縦横比を保つ。
                let ratio = r.width / max(r.height, 1)
                let w = abs(p.x - opposite.x)
                let h = w / max(ratio, 0.0001)
                corners[index] = CGPoint(x: p.x, y: opposite.y + (p.y >= opposite.y ? h : -h))
            }
            b.start = opposite
            b.end = corners[index]
        }
        return b
    }

    private func replaceSilently(_ a: Annotation) {
        document.update(a, recordUndo: false)
    }

    private func pickColor(at p: CGPoint, asSecond: Bool) {
        guard let buffer = document.pixelBuffer, let c = buffer.color(Int(p.x), Int(p.y)) else { return }
        controller?.colorPicked(c, asSecond: asSecond, averaged: false)
    }

    // MARK: - キー

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 49:  // space
            spaceHeld = true
            updateCursor()
            return
        case 51, 117:  // delete
            if document.selectedID != nil {
                document.deleteSelected()
            } else if let r = document.region {
                document.erase(region: r, textOnly: mods.contains(.option))
            }
            return
        case 36, 76:  // return
            if let r = document.region {
                document.crop(to: r)
                contentChanged()
            } else if let a = document.selected, a.kind == .text {
                beginTextEditing(a, isNew: false)
            }
            return
        case 53:  // esc
            if document.selectedID != nil || document.region != nil {
                document.selectedID = nil
                document.region = nil
            } else if document.tool != .select {
                document.tool = .select
            }
            return
        case 123, 124, 125, 126:
            moveSelection(keyCode: event.keyCode, step: mods.contains(.shift) ? 10 : 1)
            return
        default:
            break
        }
        if handleShottrKeys(event, mods: mods) { return }
        if mods.isEmpty || mods == .shift, let ch = event.charactersIgnoringModifiers?.lowercased().first {
            if let tool = Tool.allCases.first(where: { $0.key == ch }) {
                document.tool = tool
                updateCursor()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceHeld = false
            updateCursor()
        }
    }

    private var typedNumber = ""
    private var typedAt = Date.distantPast

    /// Shottr と同じ1文字の操作。扱ったら true。
    private func handleShottrKeys(_ event: NSEvent, mods: NSEvent.ModifierFlags) -> Bool {
        let chars = event.charactersIgnoringModifiers ?? ""
        // ⇧+ / ⇧-: 拡大・縮小（JIS 配列では ⇧- が「=」になる）
        if mods == .shift {
            if chars == "+" { zoomIn(); return true }
            if chars == "_" || chars == "=" { zoomOut(); return true }
        }
        guard mods.isEmpty else { return false }
        if event.keyCode == 48 {  // tab: カーソルの下の色をコピー
            if let p = hover { pickColor(at: p, asSecond: false) }
            return true
        }
        if let digit = Int(chars), chars.count == 1, let a = document.selected {
            switch a.kind {
            case .spotlight:
                // 1〜9: 暗さ
                guard digit >= 1 else { return true }
                var b = a
                b.magnification = Double(digit)
                document.update(b)
                return true
            case .step:
                // 0〜99: 番号（続けて打つと2桁）
                let now = Date()
                typedNumber = now.timeIntervalSince(typedAt) < 1 && typedNumber.count == 1 ? typedNumber + chars : chars
                typedAt = now
                var b = a
                b.number = Int(typedNumber) ?? digit
                document.update(b)
                return true
            default:
                break
            }
        }
        if document.region != nil, chars == "q" || chars == "w" {
            zoomToRegionCorner(topLeft: chars == "q")
            return true
        }
        return false
    }

    /// 囲んだ範囲を画面いっぱいに表示する（⌘2）。
    func zoomToRegion() {
        guard let r = document.region, r.width > 0, r.height > 0 else { return }
        let avail = bounds.insetBy(dx: 40, dy: 40)
        let z = min(avail.width / r.width, avail.height / r.height)
        setZoom(z, around: CGPoint(x: bounds.midX, y: bounds.midY))
        let v = toView(CGPoint(x: r.midX, y: r.midY))
        origin.x += bounds.midX - v.x
        origin.y += bounds.midY - v.y
        reposition()
        needsDisplay = true
    }

    /// 囲んだ範囲の左上（Q）・右下（W）の角を大きく表示する。
    private func zoomToRegionCorner(topLeft: Bool) {
        guard let r = document.region else { return }
        let corner = topLeft ? CGPoint(x: r.minX, y: r.minY) : CGPoint(x: r.maxX, y: r.maxY)
        setZoom(max(zoom, 8 / document.pixelsPerPoint), around: CGPoint(x: bounds.midX, y: bounds.midY))
        let v = toView(corner)
        origin.x += bounds.midX - v.x
        origin.y += bounds.midY - v.y
        reposition()
        needsDisplay = true
    }

    private func moveSelection(keyCode: UInt16, step: CGFloat) {
        guard let a = document.selected else { return }
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch keyCode {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = step
        default: dy = -step
        }
        document.update(a.offsetBy(dx: dx, dy: dy))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 文字の入力中は、入力欄に任せる。
        if window?.firstResponder is NSTextView { return super.performKeyEquivalent(with: event) }
        guard window?.isKeyWindow == true else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods.contains(.command), let ch = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        guard let controller else { return super.performKeyEquivalent(with: event) }
        switch (ch, mods) {
        case ("s", [.command]): controller.save()
        case ("s", [.command, .shift]): controller.saveAs()
        case ("p", [.command]): controller.printImage()
        case ("p", [.command, .option]): controller.pin()
        case ("o", [.command]), ("t", [.command]): controller.recognizeText()
        case ("r", [.command]): controller.rotate()
        case ("w", [.command]): window?.performClose(nil)
        case ("=", _), ("+", _), (";", _): zoomIn()
        case ("-", _): zoomOut()
        case ("0", [.command]): actualSize()
        case ("1", [.command]): fit()
        case ("2", [.command]): zoomToRegion()
        case ("c", [.command]), ("c", [.command, .shift]): controller.copyImage()
        case ("v", [.command]): controller.pasteImage()
        case ("z", [.command]): document.undo(); contentChanged()
        case ("z", [.command, .shift]): document.redo(); contentChanged()
        case ("a", [.command]): selectAllRegion()
        case ("d", [.command]): duplicateSelection()
        default:
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // メニュー（編集）から来る操作。
    @objc func undo(_ sender: Any?) { document.undo(); contentChanged() }
    @objc func redo(_ sender: Any?) { document.redo(); contentChanged() }
    @objc func copy(_ sender: Any?) { controller?.copyImage() }
    @objc func paste(_ sender: Any?) { controller?.pasteImage() }

    private func selectAllRegion() {
        document.tool = .select
        document.selectedID = nil
        document.region = document.state.canvasRect
    }

    private func duplicateSelection() {
        guard var a = document.selected else { return }
        let offset = 12 * document.pixelsPerPoint
        a = a.offsetBy(dx: offset, dy: offset)
        a.id = UUID()
        if a.kind == .step { a.number = document.state.nextStepNumber }
        document.add(a)
    }

    // MARK: - 文字の入力

    func beginTextEditing(_ a: Annotation, isNew: Bool) {
        finishTextEditing()
        editingID = a.id
        editingIsNew = isNew
        document.selectedID = a.id
        let field = NSTextField(string: a.text)
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.85)
        field.focusRingType = .none
        field.usesSingleLineMode = false
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        var fontAnnotation = a
        fontAnnotation.fontSize = a.fontSize * Double(zoom)
        field.font = Renderer.font(for: fontAnnotation)
        field.textColor = a.filled ? a.color.contrastingTextColor.nsColor : a.color.nsColor
        if a.filled { field.backgroundColor = a.color.nsColor }
        field.delegate = self
        addSubview(field)
        textField = field
        layoutTextField()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        needsDisplay = true
    }

    private func layoutTextField() {
        guard let field = textField, let id = editingID, let i = document.index(of: id) else { return }
        var a = document.state.annotations[i]
        a.text = field.stringValue
        let size = Renderer.textSize(a)
        let pad = Renderer.textPadding(a)
        let v = toView(a.start)
        let w = max((size.width + 40) * zoom, 80)
        let h = max((size.height - pad * 2) * zoom + 6, 20)
        field.frame = CGRect(x: v.x + pad * zoom - 2, y: v.y + pad * zoom - 2, width: w, height: h)
    }

    private func reposition() {
        layoutTextField()
    }

    func controlTextDidChange(_ obj: Notification) {
        layoutTextField()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        finishTextEditing()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishTextEditing()
            return true
        }
        return false
    }

    func finishTextEditing() {
        guard let field = textField, let id = editingID else { return }
        let text = field.stringValue
        textField = nil
        editingID = nil
        field.delegate = nil
        field.removeFromSuperview()
        guard let i = document.index(of: id) else { return }
        var a = document.state.annotations[i]
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.selectedID = id
            document.deleteSelected()
        } else if text != a.text || editingIsNew {
            a.text = text
            let size = Renderer.textSize(a)
            a.end = CGPoint(x: a.start.x + size.width, y: a.start.y + size.height)
            document.update(a, recordUndo: !editingIsNew)
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}
