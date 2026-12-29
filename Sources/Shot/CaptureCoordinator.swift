import AppKit
import ScreenCaptureKit
import ShotCore

/// 撮影の入口。どの撮り方でも、最後は handle(_:) で「撮ったあと」の処理をする。
final class CaptureCoordinator {
    private unowned let app: AppDelegate
    /// 「同じ範囲をもう一度」用。
    private var lastArea: (displayID: CGDirectDisplayID, rect: CGRect)?
    private var countdownTimer: Timer?

    init(app: AppDelegate) {
        self.app = app
    }

    private var settings: ShotSettings { app.settings.value }

    private var busy: Bool {
        AreaSelector.isActive || countdownTimer != nil
    }

    // MARK: - 撮り方

    func captureArea() {
        guard !busy, ScreenPermission.ensure() else { return }
        AreaSelector.start(mode: .image, settings: settings) { [weak self] outcome in
            self?.finishSelection(outcome)
        }
    }

    func captureWindow() {
        guard !busy, ScreenPermission.ensure() else { return }
        AreaSelector.start(mode: .window, settings: settings) { [weak self] outcome in
            self?.finishSelection(outcome)
        }
    }

    func captureText() {
        guard !busy, ScreenPermission.ensure() else { return }
        AreaSelector.start(mode: .text, settings: settings) { [weak self] outcome in
            guard let self else { return }
            if case .area(let result, _, _) = outcome {
                self.recognize(result.image)
            }
        }
    }

    func pickColor() {
        guard !busy, ScreenPermission.ensure() else { return }
        AreaSelector.start(mode: .color, settings: settings) { [weak self] outcome in
            guard let self, case .color(let color, let averaged) = outcome else { return }
            let text = ColorMath.string(color, format: self.settings.colorFormat)
            Exporter.copyText(text)
            HUD.show("\(averaged ? "平均の色" : "色")をコピーしました: \(text)")
            self.app.colorPanel.set(color, second: false)
            self.app.colorPanel.show()
        }
    }

    func captureScrolling() {
        guard !busy, ScreenPermission.ensure() else { return }
        AreaSelector.start(mode: .scroll, settings: settings) { [weak self] outcome in
            guard let self, case .area(_, let rect, let screen) = outcome else { return }
            ScrollingCapture.start(screen: screen, rect: rect, settings: self.settings) { result in
                if let result { self.handle(result) }
            }
        }
    }

    func captureFullscreen() {
        guard !busy, ScreenPermission.ensure() else { return }
        guard let screen = NSScreen.underMouse else { return }
        HUD.hide()
        Task { @MainActor in
            do {
                let content = try await ScreenCapturer.shareableContent()
                guard let display = ScreenCapturer.display(for: screen, in: content) else { throw ScreenCapturer.CaptureError.displayNotFound }
                let image = try await ScreenCapturer.captureDisplay(display, scale: screen.backingScaleFactor, content: content, showsCursor: self.settings.showCursor)
                self.handle(CaptureResult(image: image, pixelsPerPoint: screen.backingScaleFactor, globalRect: screen.cgFrame, displayID: screen.displayID))
            } catch {
                HUD.show("画面を撮れませんでした: \(error.localizedDescription)")
            }
        }
    }

    /// 数秒待ってから範囲を選ぶ（メニューを開いた状態などを撮るため）。
    func captureDelayed() {
        guard !busy, ScreenPermission.ensure() else { return }
        var remaining = max(1, settings.delaySeconds)
        HUD.show("\(remaining)", duration: 1.2)
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            remaining -= 1
            if remaining > 0 {
                HUD.show("\(remaining)", duration: 1.2)
            } else {
                timer.invalidate()
                self.countdownTimer = nil
                HUD.hide()
                self.captureArea()
            }
        }
    }

    func repeatLastArea() {
        guard !busy, ScreenPermission.ensure() else { return }
        guard let last = lastArea, let screen = NSScreen.withDisplayID(last.displayID) else {
            HUD.show("まだ範囲を撮っていません")
            return
        }
        let local = last.rect.offsetBy(dx: -screen.cgFrame.minX, dy: -screen.cgFrame.minY)
        Task { @MainActor in
            do {
                let content = try await ScreenCapturer.shareableContent()
                guard let display = ScreenCapturer.display(for: screen, in: content) else { throw ScreenCapturer.CaptureError.displayNotFound }
                let image = try await ScreenCapturer.captureDisplay(display, scale: screen.backingScaleFactor, content: content, sourceRect: local, excludeSelf: true, showsCursor: self.settings.showCursor)
                self.handle(CaptureResult(image: image, pixelsPerPoint: screen.backingScaleFactor, globalRect: last.rect, displayID: last.displayID))
            } catch {
                HUD.show("画面を撮れませんでした: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - 選んだあと

    private func finishSelection(_ outcome: SelectionOutcome) {
        switch outcome {
        case .area(let result, _, _):
            if let rect = result.globalRect, let id = result.displayID {
                lastArea = (id, rect)
            }
            handle(result)
        case .window(let window):
            captureWindow(window)
        case .color, .cancelled:
            break
        }
    }

    private func captureWindow(_ window: SCWindow) {
        let background = settings.windowBackground
        let solidColor = settings.windowBackgroundColor
        Task { @MainActor in
            do {
                let (image, scale) = try await ScreenCapturer.captureWindow(window, includeShadow: background != .trimmed)
                var final = image
                switch background {
                case .shadow, .trimmed:
                    break
                case .solid:
                    final = ImageUtils.composite(image, over: nil, color: solidColor) ?? image
                case .wallpaper:
                    let screen = NSScreen.screens.first { $0.cgFrame.intersects(window.frame) } ?? NSScreen.main
                    let wallpaper = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }.flatMap { ImageUtils.load(url: $0) }
                    final = ImageUtils.composite(image, over: wallpaper, color: wallpaper == nil ? solidColor : nil) ?? image
                }
                self.handle(CaptureResult(image: final, pixelsPerPoint: scale, globalRect: nil, displayID: nil))
            } catch {
                HUD.show("ウィンドウを撮れませんでした: \(error.localizedDescription)")
            }
        }
    }

    /// 撮ったあとの処理（設定による）。
    func handle(_ captured: CaptureResult) {
        let s = settings
        let id = UUID()
        var result = captured
        result.recentID = id
        app.recent.saveImage(result.image, id: id, pixelsPerPoint: result.pixelsPerPoint)
        if s.alsoCopyToClipboard && s.afterCapture != .copy {
            Exporter.copy(result.image, pixelsPerPoint: result.pixelsPerPoint)
        }
        switch s.afterCapture {
        case .editor:
            app.openEditor(image: result.image, pixelsPerPoint: result.pixelsPerPoint, state: nil, id: id)
        case .thumbnail:
            ThumbnailController.show(result, app: app)
        case .copy:
            Exporter.copy(result.image, pixelsPerPoint: result.pixelsPerPoint)
            HUD.show("コピーしました")
        case .save:
            if let url = Exporter.save(result.image, pixelsPerPoint: result.pixelsPerPoint, settings: s) {
                HUD.show("保存しました: \(url.lastPathComponent)")
            }
        }
    }

    func recognize(_ image: CGImage) {
        HUD.show("文字を読み取っています…", duration: 10)
        TextRecognizer.recognize(image, removeLineBreaks: settings.ocrRemoveLineBreaks) { result in
            if result.isEmpty {
                HUD.show("文字が見つかりませんでした")
            } else {
                Exporter.copyText(result.clipboardText)
                let text = result.clipboardText
                let preview = text.count > 60 ? String(text.prefix(60)) + "…" : text
                HUD.show(result.codes.isEmpty ? "コピーしました: \(preview)" : "QR コードを読み取りました: \(preview)", duration: 2.5)
            }
        }
    }
}
