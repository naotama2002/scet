import AppKit

/// このアプリが使う macOS の権限は「画面収録」だけ。
enum ScreenPermission {
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 初回はシステムのダイアログが出る。2回目以降は何も出ないので、設定画面を開く。
    @discardableResult
    static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 撮る前に確かめ、なければ案内する。
    static func ensure() -> Bool {
        if isGranted { return true }
        let alert = NSAlert()
        alert.messageText = "画面収録の許可が必要です"
        alert.informativeText = "スクリーンショットを撮るには、システム設定の「プライバシーとセキュリティ」→「画面収録とシステムオーディオ録音」で Shot をオンにしてください。オンにしたあと、Shot を一度終了して開き直すと使えるようになります。"
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "キャンセル")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            request()
            openSettings()
        }
        return false
    }
}
