import AppKit
import ScreenCaptureKit
import ShotCore

/// 撮った結果。
struct CaptureResult {
    var image: CGImage
    var pixelsPerPoint: CGFloat
    /// 撮った場所（全体の座標、左上原点のポイント）。ピン留めの位置や「同じ範囲」に使う。
    var globalRect: CGRect?
    var displayID: CGDirectDisplayID?
    /// 最近のスクリーンショットとして残したときの ID。
    var recentID: UUID? = nil
}

/// 範囲を選ぶ目的。
enum SelectionMode {
    case image
    case window
    case text
    case scroll
    case color

    var hint: String {
        switch self {
        case .image: return "ドラッグで範囲　クリックでウィンドウ　Space: ウィンドウを選ぶ　Z: 拡大　⇧: 正方形　⌥を押したまま離す: 調整（矢印・⌘矢印・[ ]）　F: 画面全体　Esc: やめる"
        case .window: return "撮るウィンドウをクリック　Space: 範囲で選ぶ　Esc: やめる"
        case .text: return "文字を読み取る範囲をドラッグ　Z: 拡大　Esc: やめる"
        case .scroll: return "スクロールして撮る範囲をドラッグ　Z: 拡大　Esc: やめる"
        case .color: return "クリックでその色、ドラッグで平均の色をコピー　Z: 拡大　Esc: やめる"
        }
    }
}

enum SelectionOutcome {
    case area(CaptureResult, localRect: CGRect, screen: NSScreen)
    case window(SCWindow)
    case color(RGBAColor, averaged: Bool)
    case cancelled
}

/// 画面を止めて（撮った画像を全面に出して）範囲やウィンドウを選ぶ。
final class AreaSelector {
    private static var current: AreaSelector?

    static var isActive: Bool { current != nil }

    let mode: SelectionMode
    let settings: ShotSettings
    private var completion: ((SelectionOutcome) -> Void)?
    private var overlays: [OverlayWindow] = []
    private var finished = false

    static func start(mode: SelectionMode, settings: ShotSettings, completion: @escaping (SelectionOutcome) -> Void) {
        guard current == nil else { return }
        let selector = AreaSelector(mode: mode, settings: settings, completion: completion)
        current = selector
        selector.begin()
    }

    private init(mode: SelectionMode, settings: ShotSettings, completion: @escaping (SelectionOutcome) -> Void) {
        self.mode = mode
        self.settings = settings
        self.completion = completion
    }

    private func begin() {
        HUD.hide()
        Task { @MainActor in
            do {
                let content = try await ScreenCapturer.shareableContent()
                let windows = ScreenCapturer.orderedWindows(in: content)
                var frames: [(NSScreen, CGImage)] = []
                for screen in NSScreen.screens {
                    guard let display = ScreenCapturer.display(for: screen, in: content) else { continue }
                    let image = try await ScreenCapturer.captureDisplay(
                        display,
                        scale: screen.backingScaleFactor,
                        content: content,
                        showsCursor: settings.showCursor
                    )
                    frames.append((screen, image))
                }
                guard !frames.isEmpty else { throw ScreenCapturer.CaptureError.displayNotFound }
                self.showOverlays(frames: frames, windows: windows)
            } catch {
                HUD.show("画面を撮れませんでした: \(error.localizedDescription)")
                self.finish(.cancelled)
            }
        }
    }

    private func showOverlays(frames: [(NSScreen, CGImage)], windows: [SCWindow]) {
        let mouseScreen = NSScreen.underMouse
        for (screen, image) in frames {
            let origin = screen.cgFrame.origin
            let local: [(SCWindow, CGRect)] = windows.compactMap { w in
                let r = w.frame.offsetBy(dx: -origin.x, dy: -origin.y)
                let visible = r.intersection(CGRect(origin: .zero, size: screen.frame.size))
                return visible.isNull || visible.width < 10 ? nil : (w, r)
            }
            let window = OverlayWindow(screen: screen)
            let view = OverlayView(selector: self, screen: screen, frozen: image, windows: local)
            window.contentView = view
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            overlays.append(window)
            if screen == mouseScreen || overlays.count == 1 {
                window.makeKey()
                window.makeFirstResponder(view)
            }
        }
        NSApp.activate()
        if let key = overlays.first(where: { $0.screen == mouseScreen }) ?? overlays.first {
            key.makeKeyAndOrderFront(nil)
            key.makeFirstResponder(key.contentView)
        }
        NSCursor.crosshair.set()
    }

    func finish(_ outcome: SelectionOutcome) {
        guard !finished else { return }
        finished = true
        for window in overlays {
            window.orderOut(nil)
        }
        overlays.removeAll()
        NSCursor.arrow.set()
        AreaSelector.current = nil
        let completion = self.completion
        self.completion = nil
        // オーバーレイが消えてから次の処理（ウィンドウの撮影など）をする。
        DispatchQueue.main.async {
            completion?(outcome)
        }
    }

    /// マウスが入った画面のオーバーレイにキー入力を渡す。
    func activate(_ window: NSWindow) {
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(window.contentView)
        }
    }
}

final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class OverlayView: NSView {
    private unowned let selector: AreaSelector
    private let screenRef: NSScreen
    private let frozen: CGImage
    private let windows: [(SCWindow, CGRect)]
    /// 1ポイントあたりの画素数。
    private let scale: CGFloat

    private enum DragKind {
        case none
        case creating(anchor: CGPoint)
        case moving(start: CGPoint, original: CGRect)
        case resizing(handle: Int, original: CGRect)
    }

    private var drag: DragKind = .none
    private var selection: CGRect?
    private var adjusting = false
    private var mouse: CGPoint = .zero
    private var windowMode: Bool
    private var hoveredWindow: Int?
    private var spaceHeld = false
    private var spaceMoved = false
    private var lastDragPoint: CGPoint = .zero
    private var zoomAnchor: CGPoint?
    private let zoomFactor: CGFloat = 10
    private var tracking: NSTrackingArea?

    init(selector: AreaSelector, screen: NSScreen, frozen: CGImage, windows: [(SCWindow, CGRect)]) {
        self.selector = selector
        self.screenRef = screen
        self.frozen = frozen
        self.windows = windows
        self.scale = CGFloat(frozen.width) / max(screen.frame.width, 1)
        self.windowMode = selector.mode == .window
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        if let p = window?.mouseLocationOutsideOfEventStream {
            mouse = convert(p, from: nil)
        } else {
            let global = NSEvent.mouseLocation
            mouse = CGPoint(x: global.x - screen.frame.minX, y: screen.frame.maxY - global.y)
        }
        updateHover()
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
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    // MARK: - 座標

    /// 表示上の点 → 止めた画面上の点（拡大中は 1/10 で動く＝カーソルが遅くなる）。
    private func imagePoint(_ p: CGPoint) -> CGPoint {
        guard let a = zoomAnchor else { return p }
        return CGPoint(x: a.x + (p.x - a.x) / zoomFactor, y: a.y + (p.y - a.y) / zoomFactor)
    }

    private func viewPoint(_ p: CGPoint) -> CGPoint {
        guard let a = zoomAnchor else { return p }
        return CGPoint(x: a.x + (p.x - a.x) * zoomFactor, y: a.y + (p.y - a.y) * zoomFactor)
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        Geometry.rect(from: viewPoint(r.origin), to: viewPoint(CGPoint(x: r.maxX, y: r.maxY)))
    }

    /// 画素の境目にそろえる。
    private func snap(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x * scale).rounded() / scale, y: (p.y * scale).rounded() / scale)
    }

    private func clampToBounds(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        if let a = zoomAnchor {
            ctx.translateBy(x: a.x, y: a.y)
            ctx.scaleBy(x: zoomFactor, y: zoomFactor)
            ctx.translateBy(x: -a.x, y: -a.y)
            ctx.interpolationQuality = .none
        }
        // 止めた画面。
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(frozen, in: bounds)
        ctx.restoreGState()

        let lineWidth = 1 / (zoomAnchor == nil ? 1 : zoomFactor)
        if windowMode, let index = hoveredWindow {
            let r = windows[index].1
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(r)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(lineWidth * 2)
            ctx.stroke(r.insetBy(dx: lineWidth, dy: lineWidth))
        } else if let sel = selection, sel.width > 0, sel.height > 0 {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(sel)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(lineWidth * 3)
            ctx.stroke(sel)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.stroke(sel)
        } else if selector.mode != .color {
            // 何も選んでいないときは十字線。
            let p = imagePoint(mouse)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.setLineDash(phase: 0, lengths: [4 * lineWidth, 4 * lineWidth])
            ctx.move(to: CGPoint(x: 0, y: p.y)); ctx.addLine(to: CGPoint(x: bounds.width, y: p.y))
            ctx.move(to: CGPoint(x: p.x, y: 0)); ctx.addLine(to: CGPoint(x: p.x, y: bounds.height))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        ctx.restoreGState()

        if adjusting, let sel = selection {
            drawHandles(viewRect(sel), in: ctx)
        }
        if let sel = selection, sel.width > 0 {
            drawLabel(sizeText(sel), near: viewRect(sel), in: ctx)
        }
        if zoomAnchor == nil, !windowMode || selector.mode == .color {
            drawLoupe(in: ctx)
        }
        drawHint(in: ctx)
    }

    private func sizeText(_ r: CGRect) -> String {
        SizeText.string(widthPixels: r.width * scale, heightPixels: r.height * scale, pixelsPerPoint: scale, unit: selector.settings.sizeUnit)
    }

    private func handleRects(_ r: CGRect) -> [CGRect] {
        let s: CGFloat = 8
        let xs = [r.minX, r.midX, r.maxX], ys = [r.minY, r.midY, r.maxY]
        var out: [CGRect] = []
        for (j, y) in ys.enumerated() {
            for (i, x) in xs.enumerated() where !(i == 1 && j == 1) {
                out.append(CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s))
            }
        }
        return out   // 0:左上 1:上 2:右上 3:左 4:右 5:左下 6:下 7:右下
    }

    private func drawHandles(_ r: CGRect, in ctx: CGContext) {
        for h in handleRects(r) {
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: h)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: h)
        }
    }

    private func drawLabel(_ text: String, near r: CGRect, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        var box = CGRect(x: r.minX, y: r.maxY + 6, width: size.width + 12, height: size.height + 6)
        if box.maxY > bounds.height - 4 { box.origin.y = r.minY - box.height - 6 }
        if box.minY < 4 { box.origin.y = r.minY + 6 }
        box.origin.x = min(max(box.origin.x, 4), bounds.width - box.width - 4)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.fillPath()
        s.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3))
    }

    private func drawLoupe(in ctx: CGContext) {
        let p = imagePoint(mouse)
        let px = Int(p.x * scale), py = Int(p.y * scale)
        let cells = 15
        let cell: CGFloat = 9
        let side = CGFloat(cells) * cell
        let source = CGRect(x: px - cells / 2, y: py - cells / 2, width: cells, height: cells)
        var box = CGRect(x: mouse.x + 24, y: mouse.y + 24, width: side, height: side)
        if box.maxX > bounds.width - 8 { box.origin.x = mouse.x - 24 - side }
        if box.maxY > bounds.height - 40 { box.origin.y = mouse.y - 24 - side - 28 }

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)
        ctx.restoreGState()

        // 画面の外は黒のまま。中だけ拡大して描く。
        let imageBounds = CGRect(x: 0, y: 0, width: frozen.width, height: frozen.height)
        let visible = source.intersection(imageBounds)
        if !visible.isNull, let piece = frozen.cropping(to: visible) {
            let dest = CGRect(
                x: box.minX + (visible.minX - source.minX) * cell,
                y: box.minY + (visible.minY - source.minY) * cell,
                width: visible.width * cell,
                height: visible.height * cell
            )
            ctx.saveGState()
            ctx.clip(to: box)
            ctx.interpolationQuality = .none
            ctx.translateBy(x: 0, y: dest.maxY + dest.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(piece, in: dest)
            ctx.restoreGState()
        }
        // 真ん中の画素の枠。
        let center = CGRect(x: box.minX + CGFloat(cells / 2) * cell, y: box.minY + CGFloat(cells / 2) * cell, width: cell, height: cell)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(center)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.stroke(box)

        let color = ImageUtils.color(in: frozen, x: px, y: py)
        let coord = SizeText.length(CGFloat(px), pixelsPerPoint: scale, unit: selector.settings.sizeUnit)
            + ", " + SizeText.length(CGFloat(py), pixelsPerPoint: scale, unit: selector.settings.sizeUnit)
        let text = color.map { "\(coord)   \(ColorMath.string($0, format: selector.settings.colorFormat))" } ?? coord
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        let labelBox = CGRect(x: box.minX, y: box.maxY + 4, width: max(side, size.width + 10), height: size.height + 6)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.8).cgColor)
        ctx.fill(labelBox)
        if let color {
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: labelBox.maxX - 14, y: labelBox.minY + 3, width: 10, height: labelBox.height - 6))
        }
        s.draw(at: CGPoint(x: labelBox.minX + 5, y: labelBox.minY + 3))
    }

    private func drawHint(in ctx: CGContext) {
        guard NSScreen.underMouse == screenRef else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.white,
        ]
        let text = windowMode && selector.mode == .image ? SelectionMode.window.hint : selector.mode.hint
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        let box = CGRect(x: (bounds.width - size.width) / 2 - 12, y: bounds.height - size.height - 40, width: size.width + 24, height: size.height + 10)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2, transform: nil))
        ctx.fillPath()
        s.draw(at: CGPoint(x: box.minX + 12, y: box.minY + 5))
    }

    // MARK: - マウス

    override func mouseEntered(with event: NSEvent) {
        if let window { selector.activate(window) }
    }

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        if let window, !window.isKeyWindow { selector.activate(window) }
        updateHover()
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    private func updateHover() {
        let p = imagePoint(mouse)
        hoveredWindow = windows.firstIndex { $0.1.contains(p) }
    }

    override func mouseDown(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        let p = imagePoint(mouse)
        if windowMode && selector.mode != .color {
            return   // 離したときに決める
        }
        if adjusting, let sel = selection {
            let vr = viewRect(sel)
            if let handle = handleRects(vr).firstIndex(where: { $0.insetBy(dx: -4, dy: -4).contains(mouse) }) {
                drag = .resizing(handle: handle, original: sel)
                return
            }
            if sel.contains(p) {
                drag = .moving(start: p, original: sel)
                return
            }
        }
        adjusting = false
        let start = snap(clampToBounds(p))
        drag = .creating(anchor: start)
        lastDragPoint = start
        spaceMoved = false
        selection = CGRect(origin: start, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        let p = snap(clampToBounds(imagePoint(mouse)))
        switch drag {
        case .none:
            break
        case .creating(let anchor):
            if spaceHeld {
                // Space を押している間は範囲ごと動かす。
                let dx = p.x - lastDragPoint.x, dy = p.y - lastDragPoint.y
                drag = .creating(anchor: CGPoint(x: anchor.x + dx, y: anchor.y + dy))
                selection = selection?.offsetBy(dx: dx, dy: dy)
                spaceMoved = true
            } else if event.modifierFlags.contains(.shift) {
                selection = Geometry.squareRect(from: anchor, to: p).intersection(bounds)
            } else {
                selection = Geometry.rect(from: anchor, to: p)
            }
        case .moving(let start, let original):
            var r = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            r.origin.x = min(max(r.origin.x, 0), bounds.width - r.width)
            r.origin.y = min(max(r.origin.y, 0), bounds.height - r.height)
            selection = r
        case .resizing(let handle, let original):
            selection = resize(original, handle: handle, to: p)
        }
        lastDragPoint = p
        needsDisplay = true
    }

    private func resize(_ r: CGRect, handle: Int, to p: CGPoint) -> CGRect {
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch handle {
        case 0: minX = p.x; minY = p.y
        case 1: minY = p.y
        case 2: maxX = p.x; minY = p.y
        case 3: minX = p.x
        case 4: maxX = p.x
        case 5: minX = p.x; maxY = p.y
        case 6: maxY = p.y
        default: maxX = p.x; maxY = p.y
        }
        return Geometry.rect(from: CGPoint(x: minX, y: minY), to: CGPoint(x: maxX, y: maxY))
    }

    override func mouseUp(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        let p = imagePoint(mouse)
        let wasCreating: Bool
        if case .creating = drag { wasCreating = true } else { wasCreating = false }
        drag = .none

        if windowMode && selector.mode != .color {
            chooseWindow(at: p)
            return
        }
        guard wasCreating else {
            needsDisplay = true
            return
        }
        let sel = selection ?? .zero
        let isClick = sel.width < 3 && sel.height < 3 && !spaceMoved
        if isClick {
            selection = nil
            switch selector.mode {
            case .color:
                pickColor(at: p)
            case .image:
                // クリックはその場所のウィンドウを撮る。
                if windows.contains(where: { $0.1.contains(p) }) {
                    chooseWindow(at: p)
                } else {
                    needsDisplay = true
                }
            case .window:
                chooseWindow(at: p)
            case .text, .scroll:
                needsDisplay = true
            }
            return
        }
        if selector.mode == .color {
            pickAverageColor(sel)
            return
        }
        if selector.settings.captureOnMouseUp && !event.modifierFlags.contains(.option) && selector.mode != .scroll {
            confirm()
        } else {
            adjusting = true
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        selector.finish(.cancelled)
    }

    // MARK: - キー

    override func keyDown(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        // [ ]: 四方に広げる・縮める（⇧ で10画素）。配列の違いがあるので文字で見る。
        let chars = event.charactersIgnoringModifiers ?? ""
        if chars == "]" || chars == "[" || chars == "}" || chars == "{" {
            let sign: CGFloat = (chars == "]" || chars == "}") ? 1 : -1
            grow(by: sign * (shift ? 10 : 1) / scale)
            needsDisplay = true
            return
        }
        switch event.keyCode {
        case 53:  // esc: 拡大中なら拡大をやめ、そうでなければ撮影をやめる
            if zoomAnchor != nil {
                zoomAnchor = nil
                updateHover()
            } else {
                selector.finish(.cancelled)
                return
            }
        case 49:  // space
            if isDragging {
                spaceHeld = true
            } else if !event.isARepeat, selector.mode == .image || selector.mode == .window {
                windowMode.toggle()
                selection = nil
                adjusting = false
                updateHover()
            }
        case 6:  // z
            if !event.isARepeat {
                zoomAnchor = zoomAnchor == nil ? imagePoint(mouse) : nil
                updateHover()
            }
        case 36, 76:  // return / enter
            if let sel = selection, sel.width >= 1, sel.height >= 1 {
                confirm()
                return
            }
        case 0:  // a: 範囲を中身に合わせる
            autoAdjust()
        case 3:  // f: 画面全体
            if selector.mode == .image || selector.mode == .text {
                selection = bounds
                confirm()
                return
            }
        case 123, 124, 125, 126:  // 矢印: 動かす、⌘+矢印: 大きさ（⇧ で10画素）
            nudge(keyCode: event.keyCode, step: (shift ? 10 : 1) / scale, resize: event.modifierFlags.contains(.command) || option)
        default:
            super.keyDown(with: event)
            return
        }
        needsDisplay = true
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceHeld = false
        }
    }

    override func flagsChanged(with event: NSEvent) {
        // ⇧ を押した・離したときに、ドラッグ中の形をすぐ変える。
        if case .creating(let anchor) = drag, !spaceHeld {
            let p = snap(clampToBounds(imagePoint(mouse)))
            selection = event.modifierFlags.contains(.shift)
                ? Geometry.squareRect(from: anchor, to: p).intersection(bounds)
                : Geometry.rect(from: anchor, to: p)
            needsDisplay = true
        }
    }

    private var isDragging: Bool {
        if case .none = drag { return false }
        return true
    }

    private func nudge(keyCode: UInt16, step: CGFloat, resize: Bool) {
        guard var r = selection, r.width > 0 else { return }
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch keyCode {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = step
        default: dy = -step
        }
        if resize {
            r.size.width = max(1 / scale, r.width + dx)
            r.size.height = max(1 / scale, r.height + dy)
        } else {
            r = r.offsetBy(dx: dx, dy: dy)
        }
        selection = r.intersection(bounds)
        adjusting = true
    }

    private func grow(by d: CGFloat) {
        guard let r = selection, r.width > 0 else { return }
        let g = r.insetBy(dx: -d, dy: -d)
        guard g.width >= 1 / scale, g.height >= 1 / scale else { return }
        selection = g.intersection(bounds)
        adjusting = true
    }

    private func autoAdjust() {
        guard let sel = selection, sel.width > 2, sel.height > 2 else { return }
        let pixelRect = CGRect(x: sel.minX * scale, y: sel.minY * scale, width: sel.width * scale, height: sel.height * scale)
        guard let piece = ImageUtils.crop(frozen, to: pixelRect), let buffer = ImageUtils.pixelBuffer(from: piece),
              let t = EdgeFinder.trim(in: buffer, x: 0, y: 0, width: buffer.width, height: buffer.height)
        else {
            NSSound.beep()
            return
        }
        let origin = Geometry.integral(pixelRect).origin
        selection = CGRect(
            x: (origin.x + CGFloat(t.0)) / scale,
            y: (origin.y + CGFloat(t.1)) / scale,
            width: CGFloat(t.2) / scale,
            height: CGFloat(t.3) / scale
        )
        adjusting = true
    }

    // MARK: - 決定

    private func confirm() {
        guard let sel = selection?.intersection(bounds), sel.width >= 1 / scale, sel.height >= 1 / scale else { return }
        let pixelRect = CGRect(x: sel.minX * scale, y: sel.minY * scale, width: sel.width * scale, height: sel.height * scale)
        guard let image = ImageUtils.crop(frozen, to: pixelRect) else {
            NSSound.beep()
            return
        }
        let origin = screenRef.cgFrame.origin
        let result = CaptureResult(
            image: image,
            pixelsPerPoint: scale,
            globalRect: sel.offsetBy(dx: origin.x, dy: origin.y),
            displayID: screenRef.displayID
        )
        selector.finish(.area(result, localRect: sel, screen: screenRef))
    }

    private func chooseWindow(at p: CGPoint) {
        guard let index = windows.firstIndex(where: { $0.1.contains(p) }) else {
            NSSound.beep()
            return
        }
        selector.finish(.window(windows[index].0))
    }

    private func pickColor(at p: CGPoint) {
        guard let color = ImageUtils.color(in: frozen, x: Int(p.x * scale), y: Int(p.y * scale)) else { return }
        selector.finish(.color(color, averaged: false))
    }

    private func pickAverageColor(_ r: CGRect) {
        let pixelRect = Geometry.integral(CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale))
        guard let piece = ImageUtils.crop(frozen, to: pixelRect), let buffer = ImageUtils.pixelBuffer(from: piece),
              let color = buffer.averageColor(x: 0, y: 0, width: buffer.width, height: buffer.height)
        else { return }
        selector.finish(.color(color, averaged: true))
    }
}
