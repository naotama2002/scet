import AppKit
import ScreenCaptureKit
import SwiftUI
import ShotCore

/// スクロール撮影。選んだ範囲を少しずつ撮り続け、自分でスクロールした分だけ縦につなぐ。
/// 自動ではスクロールしないので、アクセシビリティの許可は要らない。
final class ScrollingCapture: ObservableObject {
    private static var current: ScrollingCapture?

    @Published private(set) var heightText = ""
    @Published private(set) var frameCount = 0

    private let screen: NSScreen
    private let rect: CGRect           // 画面内のポイント（左上原点）
    private let scale: CGFloat
    private let maxHeight: Int
    private let sizeUnit: SizeUnit
    private var completion: ((CaptureResult?) -> Void)?

    private var content: SCShareableContent?
    private var display: SCDisplay?
    private var timer: Timer?
    private var busy = false
    private var stopped = false

    private let stitcher = ScrollStitcher()
    private var plan: StitchPlan?
    private var frames: [Int: CGImage] = [:]
    private var lastHashes: [UInt64] = []
    private var nextFrameIndex = 0

    private var border: NSPanel?
    private var controls: NSPanel?

    static func start(screen: NSScreen, rect: CGRect, settings: ShotSettings, completion: @escaping (CaptureResult?) -> Void) {
        guard current == nil else { return }
        let capture = ScrollingCapture(screen: screen, rect: rect, settings: settings, completion: completion)
        current = capture
        capture.begin()
    }

    private init(screen: NSScreen, rect: CGRect, settings: ShotSettings, completion: @escaping (CaptureResult?) -> Void) {
        self.screen = screen
        self.rect = rect
        self.scale = screen.backingScaleFactor
        self.maxHeight = settings.clampedScrollMaxHeight
        self.sizeUnit = settings.sizeUnit
        self.completion = completion
    }

    private func begin() {
        showBorder()
        showControls()
        Task { @MainActor in
            do {
                let content = try await ScreenCapturer.shareableContent()
                guard let display = ScreenCapturer.display(for: screen, in: content) else {
                    throw ScreenCapturer.CaptureError.displayNotFound
                }
                self.content = content
                self.display = display
                self.tick()
                self.startTimer()
                HUD.show("ゆっくりスクロールしてください。終わったら「完了」を押します", duration: 2.5)
            } catch {
                HUD.show("スクロール撮影を始められませんでした: \(error.localizedDescription)")
                self.end(result: nil)
            }
        }
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        guard !busy, !stopped, let content, let display else { return }
        busy = true
        Task { @MainActor in
            defer { self.busy = false }
            guard let image = try? await ScreenCapturer.captureDisplay(
                display,
                scale: scale,
                content: content,
                sourceRect: rect,
                excludeSelf: true
            ), !self.stopped,
            let buffer = ImageUtils.pixelBuffer(from: image)
            else { return }
            self.add(image: image, hashes: ScrollStitcher.rowHashes(buffer))
        }
    }

    private func add(image: CGImage, hashes: [UInt64]) {
        guard var plan else {
            var first = StitchPlan(frameHeight: image.height)
            first.start()
            plan = first
            frames[0] = image
            lastHashes = hashes
            nextFrameIndex = 1
            updateText()
            return
        }
        guard hashes.count == lastHashes.count else { return }
        let direction = stitcher.offset(previous: lastHashes, current: hashes)
        if case .none = direction { return }
        let margins = ScrollStitcher.fixedMargins(lastHashes, hashes)
        let index = nextFrameIndex
        if plan.add(frame: index, direction: direction, margins: margins, maxHeight: maxHeight) {
            frames[index] = image
            nextFrameIndex += 1
            lastHashes = hashes
            // 使われなくなった撮影は捨てる。
            let used = Set(plan.segments.map(\.frame))
            frames = frames.filter { used.contains($0.key) }
            self.plan = plan
            updateText()
        } else {
            self.plan = plan
            HUD.show("高さの上限（\(maxHeight) px）に達しました")
            finish()
        }
    }

    private func updateText() {
        let h = CGFloat(plan?.height ?? 0)
        heightText = SizeText.string(widthPixels: rect.width * scale, heightPixels: h, pixelsPerPoint: scale, unit: sizeUnit)
        frameCount = nextFrameIndex
    }

    func finish() {
        guard !stopped else { return }
        stopped = true
        timer?.invalidate()
        guard let plan, let image = compose(plan) else {
            end(result: nil)
            return
        }
        end(result: CaptureResult(image: image, pixelsPerPoint: scale, globalRect: nil, displayID: screen.displayID))
    }

    func cancel() {
        stopped = true
        timer?.invalidate()
        end(result: nil)
    }

    private func compose(_ plan: StitchPlan) -> CGImage? {
        guard let width = frames.values.first?.width else { return nil }
        let height = plan.height
        guard height > 0, let ctx = ImageUtils.makeContext(width: width, height: height) else { return nil }
        var y = 0
        for seg in plan.segments {
            guard let frame = frames[seg.frame],
                  let slice = frame.cropping(to: CGRect(x: 0, y: seg.rowStart, width: width, height: seg.rowCount))
            else { continue }
            // ビットマップは左下原点なので、上から y 行目は height - y - 行数。
            ctx.draw(slice, in: CGRect(x: 0, y: height - y - seg.rowCount, width: width, height: seg.rowCount))
            y += seg.rowCount
        }
        return ctx.makeImage()
    }

    private func end(result: CaptureResult?) {
        border?.orderOut(nil)
        controls?.orderOut(nil)
        border = nil
        controls = nil
        frames.removeAll()
        ScrollingCapture.current = nil
        let completion = self.completion
        self.completion = nil
        completion?(result)
    }

    // MARK: - 枠と操作パネル

    /// 全体の座標（左下原点）での範囲。
    private var appKitRect: CGRect {
        CGRect(x: screen.frame.minX + rect.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func showBorder() {
        let frame = appKitRect.insetBy(dx: -3, dy: -3)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true   // スクロールは下のアプリに届く
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.sharingType = .none
        panel.contentView = BorderView(frame: CGRect(origin: .zero, size: frame.size))
        panel.orderFrontRegardless()
        border = panel
    }

    private func showControls() {
        let hosting = NSHostingView(rootView: ScrollControlsView(model: self))
        let size = hosting.fittingSize
        let area = appKitRect
        var origin = CGPoint(x: area.midX - size.width / 2, y: area.minY - size.height - 10)
        if origin.y < screen.visibleFrame.minY {
            origin.y = area.maxY + 10
        }
        if origin.y + size.height > screen.visibleFrame.maxY {
            origin.y = area.minY + 10
        }
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.sharingType = .none
        panel.contentView = hosting
        panel.orderFrontRegardless()
        controls = panel
    }
}

private final class BorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setStrokeColor(NSColor.systemRed.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.stroke(bounds.insetBy(dx: 1.5, dy: 1.5))
    }
}

private struct ScrollControlsView: View {
    @ObservedObject var model: ScrollingCapture

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.and.down.text.horizontal")
            VStack(alignment: .leading, spacing: 2) {
                Text("スクロール撮影中").font(.system(size: 12, weight: .semibold))
                Text(model.heightText.isEmpty ? "準備しています…" : model.heightText)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button("中止") { model.cancel() }
            Button("完了") { model.finish() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(4)
    }
}
