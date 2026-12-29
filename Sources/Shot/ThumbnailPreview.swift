import AppKit
import SwiftUI
import ShotCore

/// 撮ったあと画面の隅に出す小さなプレビュー。しばらくすると消える（マウスを乗せている間は消えない）。
final class ThumbnailController: ObservableObject {
    private static var current: ThumbnailController?

    let capture: CaptureResult
    private unowned let app: AppDelegate
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    @Published var hovering = false {
        didSet {
            if hovering {
                hideWork?.cancel()
            } else {
                scheduleHide()
            }
        }
    }

    static func show(_ capture: CaptureResult, app: AppDelegate) {
        current?.close()
        let controller = ThumbnailController(capture: capture, app: app)
        current = controller
        controller.present()
    }

    private init(capture: CaptureResult, app: AppDelegate) {
        self.capture = capture
        self.app = app
    }

    var nsImage: NSImage {
        ImageUtils.nsImage(capture.image, pixelsPerPoint: capture.pixelsPerPoint)
    }

    private func present() {
        let hosting = NSHostingView(rootView: ThumbnailView(model: self))
        let size = hosting.fittingSize
        let screen = NSScreen.underMouse?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = CGRect(x: screen.maxX - size.width - 16, y: screen.minY + 16, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel
        scheduleHide()
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let seconds = max(2, app.settings.value.thumbnailSeconds)
        let work = DispatchWorkItem { [weak self] in self?.close() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    func close() {
        hideWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
        if ThumbnailController.current === self {
            ThumbnailController.current = nil
        }
    }

    func copy() {
        Exporter.copy(capture.image, pixelsPerPoint: capture.pixelsPerPoint)
        HUD.show("コピーしました")
        close()
    }

    func save() {
        if let url = Exporter.save(capture.image, pixelsPerPoint: capture.pixelsPerPoint, settings: app.settings.value) {
            HUD.show("保存しました: \(url.lastPathComponent)")
        }
        close()
    }

    func edit() {
        close()
        app.openEditor(capture)
    }

    func pin() {
        close()
        app.pin(capture.image, pixelsPerPoint: capture.pixelsPerPoint, at: capture.globalRect)
    }

    func recognizeText() {
        close()
        app.capture.recognize(capture.image)
    }

    func dragURL() -> URL? {
        let name = FilenameTemplate.make(template: app.settings.value.filenameTemplate, date: Date())
        return ImageUtils.temporaryFile(capture.image, pixelsPerPoint: capture.pixelsPerPoint, name: name)
    }
}

private struct ThumbnailView: View {
    @ObservedObject var model: ThumbnailController

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: model.nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 240, maxHeight: 160)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .onTapGesture(count: 2) { model.edit() }
                .onDrag {
                    if let url = model.dragURL(), let provider = NSItemProvider(contentsOf: url) {
                        return provider
                    }
                    return NSItemProvider()
                }
                .help("ダブルクリックで編集、ドラッグでほかのアプリへ")
            HStack(spacing: 6) {
                button("doc.on.doc", "コピー") { model.copy() }
                button("square.and.arrow.down", "保存") { model.save() }
                button("text.viewfinder", "文字を読み取る") { model.recognizeText() }
                button("pin", "ピン留め") { model.pin() }
                button("pencil.tip.crop.circle", "編集") { model.edit() }
                button("xmark", "閉じる") { model.close() }
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(4)
        .onHover { model.hovering = $0 }
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 26, height: 22)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}
