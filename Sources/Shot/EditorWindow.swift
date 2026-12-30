import AppKit
import SwiftUI
import ShotCore

/// 編集画面のウィンドウ。
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let shotDocument: EditorDocument
    let canvas: CanvasView
    private unowned let app: AppDelegate

    init(document: EditorDocument, app: AppDelegate) {
        self.shotDocument = document
        self.app = app
        self.canvas = CanvasView(document: document)

        let screen = NSScreen.underMouse?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let imageSize = CGSize(width: CGFloat(shotDocument.image.width) / shotDocument.pixelsPerPoint, height: CGFloat(shotDocument.image.height) / shotDocument.pixelsPerPoint)
        let width = min(max(imageSize.width + 80, 760), screen.width * 0.9)
        let height = min(max(imageSize.height + 140, 480), screen.height * 0.9)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Shot"
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 640, height: 400)
        window.setFrameOrigin(CGPoint(x: screen.midX - width / 2, y: screen.midY - height / 2))
        super.init(window: window)
        window.delegate = self
        canvas.controller = self
        canvas.settings = { [weak app] in app?.settings.value ?? ShotSettings() }
        window.contentView = NSHostingView(rootView: EditorView(document: document, controller: self))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    var settings: ShotSettings { app.settings.value }

    func present() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(canvas)
        DispatchQueue.main.async { self.canvas.fit() }
    }

    func windowWillClose(_ notification: Notification) {
        canvas.finishTextEditing()
        app.recent.saveState(shotDocument.state, id: shotDocument.id)
        app.editorClosed(self)
    }

    // MARK: - 書き出し

    private func rendered() -> CGImage? {
        canvas.finishTextEditing()
        guard let image = shotDocument.render() else {
            HUD.show("画像を作れませんでした")
            return nil
        }
        app.recent.saveState(shotDocument.state, id: shotDocument.id)
        return image
    }

    func copyImage() {
        guard let image = rendered() else { return }
        Exporter.copy(image, pixelsPerPoint: shotDocument.outputPixelsPerPoint)
        HUD.show("コピーしました")
        shotDocument.flash(.copied)
        if settings.closeEditorAfterCopy { window?.close() }
    }

    func save() {
        guard let image = rendered() else { return }
        if let url = Exporter.save(image, pixelsPerPoint: shotDocument.outputPixelsPerPoint, settings: settings) {
            // コピーと同じ形で知らせる（ファイル名は2行目）。
            HUD.show("保存しました\n\(url.lastPathComponent)")
            shotDocument.flash(.saved)
            if settings.closeEditorAfterSave { window?.close() }
        }
    }

    func saveAs() {
        guard let image = rendered() else { return }
        Exporter.saveAs(image, pixelsPerPoint: shotDocument.outputPixelsPerPoint, settings: settings, window: window)
    }

    func printImage() {
        guard let image = rendered() else { return }
        Exporter.print(image, pixelsPerPoint: shotDocument.outputPixelsPerPoint)
    }

    func pin() {
        guard let image = rendered() else { return }
        app.pin(image, pixelsPerPoint: shotDocument.outputPixelsPerPoint, at: nil)
    }

    /// ドラッグで渡すファイル。
    func dragFileURL() -> URL? {
        guard let image = rendered() else { return nil }
        let name = FilenameTemplate.make(template: settings.filenameTemplate, date: Date())
        return ImageUtils.temporaryFile(image, pixelsPerPoint: shotDocument.outputPixelsPerPoint, name: name)
    }

    // MARK: - 文字・色

    /// 範囲があればその中、なければ全体の文字を読み取ってコピーする。
    func recognizeText() {
        let source: CGImage?
        if let region = shotDocument.region {
            source = ImageUtils.crop(shotDocument.image, to: region)
        } else {
            source = shotDocument.render()
        }
        guard let image = source else { return }
        HUD.show("文字を読み取っています…", duration: 10)
        TextRecognizer.recognize(image, removeLineBreaks: settings.ocrRemoveLineBreaks) { result in
            if result.isEmpty {
                HUD.show("文字が見つかりませんでした")
            } else {
                Exporter.copyText(result.clipboardText)
                let preview = result.clipboardText.prefix(60)
                HUD.show("コピーしました: \(preview)\(result.clipboardText.count > 60 ? "…" : "")", duration: 2.5)
            }
        }
    }

    func colorPicked(_ color: RGBAColor, asSecond: Bool, averaged: Bool) {
        app.colorPanel.set(color, second: asSecond)
        if !asSecond {
            Exporter.copyText(ColorMath.string(color, format: settings.colorFormat))
            HUD.show("\(averaged ? "平均の色" : "色")をコピーしました: \(ColorMath.string(color, format: settings.colorFormat))")
        }
        app.colorPanel.show()
    }

    func showColorPanel() {
        app.colorPanel.show()
    }

    // MARK: - 画像の操作

    func rotate() {
        canvas.finishTextEditing()
        shotDocument.rotateClockwise()
        canvas.fit()
    }

    func resizePrompt() {
        let alert = NSAlert()
        alert.messageText = "画像の大きさを変える"
        alert.informativeText = "倍率（%）を入れてください。注釈も一緒に変わります。"
        let field = NSTextField(string: "50")
        field.frame = CGRect(x: 0, y: 0, width: 120, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "変える")
        alert.addButton(withTitle: "キャンセル")
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn,
                  let percent = Double(field.stringValue.trimmingCharacters(in: .whitespaces)), percent > 0, percent <= 800
            else { return }
            self.shotDocument.resize(factor: CGFloat(percent / 100))
            self.canvas.fit()
        }
    }

    func addImageFromFile(_ placement: ImagePlacement) {
        for url in Exporter.openImagePanel() {
            guard let image = ImageUtils.load(url: url) else { continue }
            shotDocument.addImage(image, pixelsPerPoint: ImageUtils.pixelsPerPoint(url: url), placement: placement)
        }
        canvas.contentChanged()
    }

    /// クリップボードの画像を重ねる。
    func pasteImage() {
        let pb = NSPasteboard.general
        guard let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage], let first = images.first,
              let cg = ImageUtils.cgImage(from: first)
        else {
            HUD.show("クリップボードに画像がありません")
            return
        }
        let scale = first.size.width > 0 ? max(1, (CGFloat(cg.width) / first.size.width).rounded()) : 1
        shotDocument.addImage(cg, pixelsPerPoint: scale, placement: .overlay)
        canvas.contentChanged()
    }

    func setBackdrop(_ body: (inout Backdrop) -> Void) {
        shotDocument.setBackdrop(body)
        canvas.contentChanged()
    }

    func toggleTransparentCanvas() {
        shotDocument.commit { $0.canvasFill = $0.canvasFill == nil ? .white : nil }
    }

    func resetCrop() {
        shotDocument.commit { $0.canvasRect = CGRect(x: 0, y: 0, width: self.shotDocument.image.width, height: self.shotDocument.image.height) }
        canvas.contentChanged()
    }
}

// MARK: - 画面（SwiftUI）

struct EditorView: View {
    @ObservedObject var document: EditorDocument
    let controller: EditorWindowController

    var body: some View {
        VStack(spacing: 0) {
            EditorToolbar(document: document, controller: controller)
            Divider()
            CanvasHost(canvas: controller.canvas)
            Divider()
            HStack {
                Text(document.tool.hint)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu(document.statusText.isEmpty ? "表示" : document.statusText) {
                    Button("全体を表示（⌘1）") { controller.canvas.fit() }
                    Button("実際の大きさ（⌘0）") { controller.canvas.actualSize() }
                    Button("拡大（⌘+ / ⇧+）") { controller.canvas.zoomIn() }
                    Button("縮小（⌘- / ⇧-）") { controller.canvas.zoomOut() }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .onChange(of: document.color) { document.applyStyleToSelection() }
        .onChange(of: document.lineWidth) { document.applyStyleToSelection() }
        .onChange(of: document.fontSize) { document.applyStyleToSelection() }
        .onChange(of: document.filled) { document.applyStyleToSelection() }
        .onChange(of: document.handDrawn) { document.applyStyleToSelection() }
        .onChange(of: document.state.canvasRect) { controller.canvas.contentChanged() }
        .onChange(of: document.state.backdrop) { controller.canvas.contentChanged() }
    }
}

private struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView

    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ nsView: CanvasView, context: Context) {}
}

private struct EditorToolbar: View {
    @ObservedObject var document: EditorDocument
    let controller: EditorWindowController

    private let mainTools: [Tool] = [.select, .arrow, .line, .rectangle, .oval, .text, .pen, .highlighter, .step]
    private let moreTools: [Tool] = [.spotlight, .magnifier, .blur, .pixelate, .erase, .ruler, .color]

    var body: some View {
        HStack(spacing: 4) {
            saveCopyButtons
            Divider().frame(height: 20)
            ForEach(mainTools + moreTools) { tool in
                ToolButton(tool: tool, selected: document.tool == tool) {
                    document.tool = tool
                    controller.window?.makeFirstResponder(controller.canvas)
                }
            }
            Divider().frame(height: 20)
            styleControls
            Divider().frame(height: 20)
            moreMenu
            Spacer(minLength: 8)
            actionButtons
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { document.color.swiftUIColor },
            set: { document.color = RGBAColor(nsColor: NSColor($0)) }
        )
    }

    @ViewBuilder
    private var styleControls: some View {
        Menu {
            ForEach(Array(RGBAColor.palette.enumerated()), id: \.offset) { item in
                let c = item.element
                Button {
                    document.color = c
                } label: {
                    Label(ColorMath.hex(c), systemImage: document.color == c ? "checkmark.circle.fill" : "circle.fill")
                }
            }
        } label: {
            Circle().fill(document.color.swiftUIColor).frame(width: 16, height: 16)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("色")
        ColorPicker("", selection: colorBinding, supportsOpacity: false)
            .labelsHidden()
            .frame(width: 26)
            .help("ほかの色")
        Menu {
            ForEach([1.0, 2, 3, 4, 6, 8, 12], id: \.self) { w in
                Button("\(Int(w)) pt\(document.lineWidth == w ? " ✓" : "")") { document.lineWidth = w }
            }
        } label: {
            Image(systemName: "lineweight")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("線の太さ")
        Menu {
            ForEach([12.0, 14, 18, 24, 32, 48, 64], id: \.self) { s in
                Button("\(Int(s)) pt\(document.fontSize == s ? " ✓" : "")") { document.fontSize = s }
            }
        } label: {
            Image(systemName: "textformat.size")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("文字と番号の大きさ")
        Toggle(isOn: $document.filled) { Image(systemName: "square.fill") }
            .toggleStyle(.button)
            .help("塗りつぶし（四角・楕円・文字の背景・丸いスポットライト）")
        Toggle(isOn: $document.handDrawn) { Image(systemName: "pencil.and.scribble") }
            .toggleStyle(.button)
            .help("手書き風")
    }

    private var moreMenu: some View {
        Menu {
            Section("背景") {
                Toggle("背景を付ける", isOn: Binding(
                    get: { document.state.backdrop.enabled },
                    set: { v in controller.setBackdrop { $0.enabled = v } }
                ))
                Menu("背景の色") {
                    ForEach(0..<BackdropPresets.gradients.count, id: \.self) { i in
                        Button("グラデーション \(i + 1)\(document.state.backdrop.preset == i ? " ✓" : "")") {
                            controller.setBackdrop { $0.preset = i; $0.enabled = true }
                        }
                    }
                }
                Menu("余白") {
                    ForEach([16.0, 32, 64, 96, 128], id: \.self) { p in
                        Button("\(Int(p)) pt") {
                            let ppp = Double(document.pixelsPerPoint)
                            controller.setBackdrop { $0.padding = p * ppp; $0.enabled = true }
                        }
                    }
                }
                Menu("角の丸み") {
                    ForEach([0.0, 6, 12, 20], id: \.self) { r in
                        Button("\(Int(r)) pt") {
                            let ppp = Double(document.pixelsPerPoint)
                            controller.setBackdrop { $0.cornerRadius = r * ppp }
                        }
                    }
                }
                Toggle("影", isOn: Binding(
                    get: { document.state.backdrop.shadow },
                    set: { v in controller.setBackdrop { $0.shadow = v } }
                ))
            }
            Section("画像") {
                Button("時計回りに回転（⌘R）") { controller.rotate() }
                Button("大きさを変える…") { controller.resizePrompt() }
                Button("切り抜きを元に戻す") { controller.resetCrop() }
                Button(document.state.canvasFill == nil ? "余白を白にする" : "余白を透明にする") { controller.toggleTransparentCanvas() }
            }
            Section("合成") {
                Button("右に画像を並べる…") { controller.addImageFromFile(.right) }
                Button("下に画像を並べる…") { controller.addImageFromFile(.below) }
                Button("画像を重ねる…") { controller.addImageFromFile(.overlay) }
                Button("クリップボードの画像を重ねる（⌘V）") { controller.pasteImage() }
            }
            Section("注釈") {
                Button("選んだ注釈を最前面へ") { document.bringSelectedToFront() }
                    .disabled(document.selectedID == nil)
                Button("ガイド線を消す") { document.guides = [] }
                    .disabled(document.guides.isEmpty)
            }
            Section {
                Button("文字を読み取ってコピー（⌘O）") { controller.recognizeText() }
                Button("色とコントラスト…") { controller.showColorPanel() }
                Button("印刷…（⌘P）") { controller.printImage() }
                Button("別名で保存…（⇧⌘S）") { controller.saveAs() }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("そのほか")
    }

    @ViewBuilder
    private var actionButtons: some View {
        Button { document.undo(); controller.canvas.contentChanged() } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(!document.canUndo)
            .help("取り消す（⌘Z）")
        Button { controller.recognizeText() } label: { Image(systemName: "text.viewfinder") }
            .help("文字を読み取ってコピー（⌘O）")
        Button { controller.pin() } label: { Image(systemName: "pin") }
            .help("画面に貼り付けておく（⌥⌘P）")
        Image(systemName: "hand.draw")
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
            .help("ここからほかのアプリへドラッグ")
            .onDrag {
                if let url = controller.dragFileURL(), let provider = NSItemProvider(contentsOf: url) {
                    return provider
                }
                return NSItemProvider()
            }
    }

    /// 左端の保存・コピー。押したあと少しの間チェックマークに変わる。
    @ViewBuilder
    private var saveCopyButtons: some View {
        Button { controller.save() } label: {
            Label(document.flashing == .saved ? "保存しました" : "保存",
                  systemImage: document.flashing == .saved ? "checkmark.circle.fill" : "square.and.arrow.down")
        }
        .foregroundStyle(document.flashing == .saved ? Color.green : Color.primary)
        .help("保存（⌘S）")
        Button { controller.copyImage() } label: {
            Label(document.flashing == .copied ? "コピーしました" : "コピー",
                  systemImage: document.flashing == .copied ? "checkmark.circle.fill" : "doc.on.doc")
        }
        .foregroundStyle(document.flashing == .copied ? Color.green : Color.primary)
        .help("コピー（⌘C）")
    }
}

private struct ToolButton: View {
    let tool: Tool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .frame(width: 22, height: 20)
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.borderless)
        .help("\(tool.label)（\(String(tool.key).uppercased())）")
    }
}
