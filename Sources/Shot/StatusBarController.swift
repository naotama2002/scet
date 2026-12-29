import AppKit
import ShotCore

/// メニューバーのアイコンとメニュー。
final class StatusBarController: NSObject, NSMenuDelegate {
    private unowned let app: AppDelegate
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    init(app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        item.menu = menu
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Shot")
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(item)
    }

    private func add(_ title: String, _ shortcut: KeyShortcut? = nil, enabled: Bool = true, _ action: @escaping () -> Void) {
        let text = shortcut.map { "\(title)　\($0.displayString)" } ?? title
        let i = ClosureMenuItem(title: text) {
            // メニューが閉じてから動かす（メニューが写り込まないように）。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { action() }
        }
        i.isEnabled = enabled
        menu.addItem(i)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = app.settings.value
        let capture = app.capture!

        add("範囲を撮る", s.areaShortcut) { capture.captureArea() }
        add("全画面を撮る", s.fullscreenShortcut) { capture.captureFullscreen() }
        add("ウィンドウを撮る", s.windowShortcut) { capture.captureWindow() }
        add("スクロールして撮る", s.scrollingShortcut) { capture.captureScrolling() }
        add("\(s.delaySeconds)秒後に範囲を撮る", s.delayedShortcut) { capture.captureDelayed() }
        add("同じ範囲をもう一度撮る", s.repeatAreaShortcut) { capture.repeatLastArea() }
        menu.addItem(.separator())
        add("範囲の文字を読み取ってコピー", s.textRecognitionShortcut) { capture.captureText() }
        add("画面の色を拾う", s.colorPickerShortcut) { capture.pickColor() }
        menu.addItem(.separator())
        add("画像を開く…") { [weak app] in app?.openImageFiles() }
        add("クリップボードの画像を編集") { [weak app] in app?.openClipboardImage() }
        add("最後のスクリーンショットを開く") { [weak app] in app?.openLast() }

        let recentItem = NSMenuItem(title: "最近のスクリーンショット", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        let entries = app.recent.entries().prefix(15)
        for entry in entries {
            let id = entry.id
            let i = ClosureMenuItem(title: formatter.string(from: entry.date)) { [weak app] in app?.openRecent(id) }
            if let thumb = NSImage(contentsOf: entry.imageURL) {
                let h: CGFloat = 32
                let w = min(80, h * thumb.size.width / max(thumb.size.height, 1))
                thumb.size = NSSize(width: max(w, 1), height: h)
                i.image = thumb
            }
            sub.addItem(i)
        }
        if entries.isEmpty {
            let none = NSMenuItem(title: "まだありません", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        } else {
            sub.addItem(.separator())
            sub.addItem(ClosureMenuItem(title: "履歴を消去") { [weak app] in app?.recent.removeAll() })
        }
        recentItem.submenu = sub
        menu.addItem(recentItem)

        if app.pinCount > 0 {
            add("ピン留めをすべて閉じる") { [weak app] in app?.closeAllPins() }
        }

        menu.addItem(.separator())
        if !ScreenPermission.isGranted {
            add("画面収録を許可…") {
                ScreenPermission.request()
                ScreenPermission.openSettings()
            }
        }
        menu.addItem(ClosureMenuItem(title: "設定…", keyEquivalent: ",") { [weak app] in app?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "終了", keyEquivalent: "q") { NSApp.terminate(nil) })
    }
}
