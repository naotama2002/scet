import AppKit
import Combine
import ShotCore

/// 設定を保持し、変わるたびに保存する。
final class SettingsModel: ObservableObject {
    @Published var value: ShotSettings {
        didSet { value.save(to: .standard) }
    }

    init() {
        value = ShotSettings.load(from: .standard)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = SettingsModel()
    private(set) var capture: CaptureCoordinator!
    private(set) var recent: RecentStore!
    private(set) var colorPanel: ColorPanelController!
    private var statusBar: StatusBarController?
    private var settingsWindow: SettingsWindowController?
    private var editors: [EditorWindowController] = []
    private var pins: [PinWindowController] = []
    private var cancellables = Set<AnyCancellable>()

    private enum HotKeyID: UInt32 {
        case area = 1, fullscreen, window, scrolling, text, delayed, repeatArea, color
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        recent = RecentStore(limit: settings.value.recentCount)
        colorPanel = ColorPanelController { [weak self] in self?.settings.value ?? ShotSettings() }
        capture = CaptureCoordinator(app: self)
        installMainMenu()

        applySettings(settings.value)
        settings.$value
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newValue in
                // didSet より前に届くので、次の周回で反映する。
                DispatchQueue.main.async { self?.applySettings(newValue) }
            }
            .store(in: &cancellables)

        // 初回だけ、画面収録の許可を案内する。
        let promptedKey = "Shot.didPromptScreenRecording"
        if !ScreenPermission.isGranted && !UserDefaults.standard.bool(forKey: promptedKey) {
            UserDefaults.standard.set(true, forKey: promptedKey)
            ScreenPermission.request()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyCenter.shared.unregisterAll()
    }

    /// メニューバーのアイコンを隠しているとき、アプリを開き直すと設定を出す。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSettings() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - URL スキーム（shot://area など。設定でオンにしたときだけ）

    func application(_ application: NSApplication, open urls: [URL]) {
        guard settings.value.acceptURLScheme else { return }
        for url in urls where url.scheme?.lowercased() == "shot" {
            switch (url.host ?? "").lowercased() {
            case "area": capture.captureArea()
            case "fullscreen": capture.captureFullscreen()
            case "window": capture.captureWindow()
            case "scroll": capture.captureScrolling()
            case "text": capture.captureText()
            case "delayed": capture.captureDelayed()
            case "repeat": capture.repeatLastArea()
            case "color": capture.pickColor()
            case "last": openLast()
            default: break
            }
        }
    }

    // MARK: - 設定の反映

    private func applySettings(_ s: ShotSettings) {
        registerHotKeys(s)
        recent.limit = s.recentCount
        recent.prune()
        if s.showMenuBarIcon {
            if statusBar == nil { statusBar = StatusBarController(app: self) }
        } else {
            statusBar?.remove()
            statusBar = nil
        }
    }

    private func registerHotKeys(_ s: ShotSettings) {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        let table: [(HotKeyID, KeyShortcut?, () -> Void)] = [
            (.area, s.areaShortcut, { [weak self] in self?.capture.captureArea() }),
            (.fullscreen, s.fullscreenShortcut, { [weak self] in self?.capture.captureFullscreen() }),
            (.window, s.windowShortcut, { [weak self] in self?.capture.captureWindow() }),
            (.scrolling, s.scrollingShortcut, { [weak self] in self?.capture.captureScrolling() }),
            (.text, s.textRecognitionShortcut, { [weak self] in self?.capture.captureText() }),
            (.delayed, s.delayedShortcut, { [weak self] in self?.capture.captureDelayed() }),
            (.repeatArea, s.repeatAreaShortcut, { [weak self] in self?.capture.repeatLastArea() }),
            (.color, s.colorPickerShortcut, { [weak self] in self?.capture.pickColor() }),
        ]
        for (id, shortcut, handler) in table {
            if let shortcut {
                center.register(id: id.rawValue, shortcut: shortcut, handler: handler)
            }
        }
    }

    /// アクセサリーアプリでも ⌘C・⌘V・⌘Z などが入力欄で効くように、見えないメインメニューを用意する。
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "設定…", action: #selector(showSettingsAction), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Shot を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "ウインドウ")
        windowMenu.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }

    @objc private func showSettingsAction() {
        showSettings()
    }

    // MARK: - 画面

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(app: self)
        }
        NSApp.activate()
        settingsWindow?.window?.center()
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    func openEditor(_ result: CaptureResult) {
        let id = result.recentID ?? UUID()
        if result.recentID == nil {
            recent.saveImage(result.image, id: id, pixelsPerPoint: result.pixelsPerPoint)
        }
        openEditor(image: result.image, pixelsPerPoint: result.pixelsPerPoint, state: nil, id: id)
    }

    func openEditor(image: CGImage, pixelsPerPoint: CGFloat, state: EditorState?, id: UUID) {
        let document = EditorDocument(id: id, image: image, state: state, pixelsPerPoint: pixelsPerPoint, settings: settings.value)
        let controller = EditorWindowController(document: document, app: self)
        editors.append(controller)
        controller.present()
    }

    func editorClosed(_ controller: EditorWindowController) {
        editors.removeAll { $0 === controller }
    }

    func pin(_ image: CGImage, pixelsPerPoint: CGFloat, at globalRect: CGRect?) {
        let controller = PinWindowController(image: image, pixelsPerPoint: pixelsPerPoint, globalRect: globalRect, app: self)
        pins.append(controller)
        controller.show()
    }

    func pinClosed(_ controller: PinWindowController) {
        pins.removeAll { $0 === controller }
    }

    func closeAllPins() {
        for pin in pins { pin.window?.close() }
    }

    var pinCount: Int { pins.count }

    func openRecent(_ id: UUID) {
        guard let loaded = recent.load(id) else {
            HUD.show("見つかりませんでした")
            return
        }
        openEditor(image: loaded.0, pixelsPerPoint: loaded.2, state: loaded.1, id: id)
    }

    func openLast() {
        guard let first = recent.entries().first else {
            HUD.show("最近のスクリーンショットはありません")
            return
        }
        openRecent(first.id)
    }

    func openImageFiles() {
        for url in Exporter.openImagePanel() {
            guard let image = ImageUtils.load(url: url) else {
                HUD.show("開けませんでした: \(url.lastPathComponent)")
                continue
            }
            let id = UUID()
            let ppp = ImageUtils.pixelsPerPoint(url: url)
            recent.saveImage(image, id: id, pixelsPerPoint: ppp)
            openEditor(image: image, pixelsPerPoint: ppp, state: nil, id: id)
        }
    }

    func openClipboardImage() {
        guard let images = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
              let first = images.first, let cg = ImageUtils.cgImage(from: first)
        else {
            HUD.show("クリップボードに画像がありません")
            return
        }
        let ppp = first.size.width > 0 ? max(1, (CGFloat(cg.width) / first.size.width).rounded()) : 1
        let id = UUID()
        recent.saveImage(cg, id: id, pixelsPerPoint: ppp)
        openEditor(image: cg, pixelsPerPoint: ppp, state: nil, id: id)
    }
}
