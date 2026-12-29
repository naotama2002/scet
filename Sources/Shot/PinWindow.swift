import AppKit
import ShotCore

/// 画像を最前面に貼り付けておく（ピン留め）。
/// ドラッグで移動、スクロールで大きさ、⌥スクロールで透明度、ダブルクリックで編集、Esc で閉じる。
final class PinWindowController: NSWindowController, NSWindowDelegate {
    private let image: CGImage
    private let pixelsPerPoint: CGFloat
    private unowned let app: AppDelegate
    private var zoom: CGFloat = 1

    init(image: CGImage, pixelsPerPoint: CGFloat, globalRect: CGRect?, app: AppDelegate) {
        self.image = image
        self.pixelsPerPoint = max(pixelsPerPoint, 1)
        self.app = app
        let size = CGSize(width: CGFloat(image.width) / self.pixelsPerPoint, height: CGFloat(image.height) / self.pixelsPerPoint)
        let panel = PinPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentAspectRatio = size
        super.init(window: panel)
        panel.delegate = self
        let view = PinView(controller: self)
        view.image = ImageUtils.nsImage(image, pixelsPerPoint: self.pixelsPerPoint)
        panel.contentView = view

        // 撮った場所にそのまま置く。わからなければマウスのある画面の真ん中。
        if let globalRect, let primary = NSScreen.screens.first {
            let origin = CGPoint(x: globalRect.minX, y: primary.frame.height - globalRect.maxY)
            panel.setFrameOrigin(origin)
        } else if let screen = NSScreen.underMouse?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2))
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    func show() {
        window?.orderFrontRegardless()
        window?.makeKey()
        window?.makeFirstResponder(window?.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        app.pinClosed(self)
    }

    func scale(by factor: CGFloat, around point: CGPoint) {
        guard let window else { return }
        let newZoom = min(max(zoom * factor, 0.1), 8)
        let base = CGSize(width: CGFloat(image.width) / pixelsPerPoint, height: CGFloat(image.height) / pixelsPerPoint)
        let newSize = CGSize(width: base.width * newZoom, height: base.height * newZoom)
        let frame = window.frame
        // マウスの位置を中心に大きさを変える。
        let rx = (point.x - frame.minX) / max(frame.width, 1)
        let ry = (point.y - frame.minY) / max(frame.height, 1)
        let origin = CGPoint(x: point.x - newSize.width * rx, y: point.y - newSize.height * ry)
        zoom = newZoom
        window.setFrame(CGRect(origin: origin, size: newSize), display: true)
    }

    func changeOpacity(by delta: CGFloat) {
        guard let window else { return }
        window.alphaValue = min(max(window.alphaValue + delta, 0.15), 1)
    }

    func edit() {
        app.openEditor(image: image, pixelsPerPoint: pixelsPerPoint, state: nil, id: UUID())
        window?.close()
    }

    func copyImage() {
        Exporter.copy(image, pixelsPerPoint: pixelsPerPoint)
        HUD.show("コピーしました")
    }

    func save() {
        if let url = Exporter.save(image, pixelsPerPoint: pixelsPerPoint, settings: app.settings.value) {
            HUD.show("保存しました: \(url.lastPathComponent)")
        }
    }

    func toggleHalfTransparent() {
        guard let window else { return }
        window.alphaValue = window.alphaValue < 0.99 ? 1 : 0.5
    }

    func actualSize() {
        guard let window else { return }
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        scale(by: 1 / zoom, around: center)
    }
}

private final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PinView: NSImageView {
    unowned let controller: PinWindowController

    init(controller: PinWindowController) {
        self.controller = controller
        super.init(frame: .zero)
        imageScaling = .scaleAxesIndependently
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.black.withAlphaComponent(0.25).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    override var mouseDownCanMoveWindow: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            controller.edit()
            return
        }
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        if event.modifierFlags.contains(.option) {
            controller.changeOpacity(by: delta)
        } else {
            controller.scale(by: 1 + delta, around: NSEvent.mouseLocation)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: window?.close()
        default: super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func item(_ title: String, _ action: @escaping () -> Void) {
            let i = ClosureMenuItem(title: title, action: action)
            menu.addItem(i)
        }
        let c = controller
        item("編集") { c.edit() }
        item("コピー") { c.copyImage() }
        item("保存") { c.save() }
        menu.addItem(.separator())
        item("半透明にする／戻す") { c.toggleHalfTransparent() }
        item("実際の大きさ") { c.actualSize() }
        menu.addItem(.separator())
        item("閉じる") { [weak self] in self?.window?.close() }
        return menu
    }
}

/// 押されたら閉じ込めた処理を呼ぶメニュー項目。
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    @objc private func fire() {
        handler()
    }
}
