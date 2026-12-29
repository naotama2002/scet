import AppKit
import ServiceManagement
import SwiftUI
import ShotCore

final class SettingsWindowController: NSWindowController {
    init(app: AppDelegate) {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 560, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Shot の設定"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentView = NSHostingView(rootView: SettingsView(model: app.settings, app: app))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    let app: AppDelegate

    var body: some View {
        TabView {
            GeneralTab(model: model).tabItem { Label("一般", systemImage: "gearshape") }
            ShortcutsTab(model: model).tabItem { Label("ショートカット", systemImage: "keyboard") }
            CaptureTab(model: model).tabItem { Label("撮影", systemImage: "camera.viewfinder") }
            SaveTab(model: model).tabItem { Label("保存", systemImage: "folder") }
            EditTab(model: model).tabItem { Label("編集", systemImage: "pencil.tip") }
        }
        .padding(16)
        .frame(width: 560, height: 560)
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    @State private var permitted = ScreenPermission.isGranted
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("撮ったあと") {
                Picker("撮ったあと", selection: $model.value.afterCapture) {
                    ForEach(AfterCaptureAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("いつもクリップボードにもコピーする", isOn: $model.value.alsoCopyToClipboard)
                Stepper("プレビューを出す時間: \(model.value.thumbnailSeconds) 秒", value: $model.value.thumbnailSeconds, in: 2...30)
            }
            Section("権限") {
                HStack {
                    Image(systemName: permitted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(permitted ? Color.green : Color.orange)
                    Text(permitted ? "画面収録は許可されています" : "画面収録が許可されていません")
                    Spacer()
                    if !permitted {
                        Button("システム設定を開く") {
                            ScreenPermission.request()
                            ScreenPermission.openSettings()
                        }
                    }
                }
                Text("Shot が使う権限は画面収録だけです。アクセシビリティ・入力監視・フルディスクアクセスは使いません。外部との通信もしません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("そのほか") {
                Toggle("ログイン時に起動", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { setLaunchAtLogin(launchAtLogin) }
                Toggle("メニューバーにアイコンを出す", isOn: $model.value.showMenuBarIcon)
                if !model.value.showMenuBarIcon {
                    Text("アイコンを隠したあとは、Finder で Shot をもう一度開くとこの設定が出ます。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Stepper("最近のスクリーンショットを残す数: \(model.value.recentCount)", value: $model.value.recentCount, in: 0...100)
                Toggle("URL スキーム（shot://area など）で撮影を受け付ける", isOn: $model.value.acceptURLScheme)
                Text("ほかのアプリ（Raycast や Alfred など）から撮影を始めたいときだけオンにしてください。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { permitted = ScreenPermission.isGranted }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            HUD.show("ログイン項目を変更できませんでした: \(error.localizedDescription)")
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

private struct ShortcutsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                row("範囲を撮る", $model.value.areaShortcut)
                row("全画面を撮る", $model.value.fullscreenShortcut)
                row("ウィンドウを撮る", $model.value.windowShortcut)
                row("スクロールして撮る", $model.value.scrollingShortcut)
                row("数秒後に範囲を撮る", $model.value.delayedShortcut)
                row("同じ範囲をもう一度撮る", $model.value.repeatAreaShortcut)
                row("範囲の文字を読み取ってコピー", $model.value.textRecognitionShortcut)
                row("画面の色を拾う", $model.value.colorPickerShortcut)
            } footer: {
                Text("欄をクリックしてからキーを押します。⌫ で「なし」、esc で取り消し。macOS の ⌘⇧3・⌘⇧4 を使いたいときは、先にシステム設定の「キーボード」→「キーボードショートカット」→「スクリーンショット」で外してください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ title: String, _ binding: Binding<KeyShortcut?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            ShortcutField(shortcut: binding)
                .frame(width: 150, height: 24)
        }
    }
}

private struct CaptureTab: View {
    @ObservedObject var model: SettingsModel

    private var backgroundColor: Binding<Color> {
        Binding(
            get: { model.value.windowBackgroundColor.swiftUIColor },
            set: { model.value.windowBackgroundColor = RGBAColor(nsColor: NSColor($0)) }
        )
    }

    var body: some View {
        Form {
            Section("範囲") {
                Toggle("指を離したらすぐ撮る（オフなら Enter で確定するまで調整できます）", isOn: $model.value.captureOnMouseUp)
                Toggle("マウスポインタも写す", isOn: $model.value.showCursor)
                Stepper("遅らせる秒数: \(model.value.delaySeconds) 秒", value: $model.value.delaySeconds, in: 1...30)
            }
            Section("ウィンドウ") {
                Picker("背景", selection: $model.value.windowBackground) {
                    ForEach(WindowBackground.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                ColorPicker("単色の背景の色", selection: backgroundColor, supportsOpacity: false)
            }
            Section("スクロール撮影") {
                Stepper("高さの上限: \(model.value.clampedScrollMaxHeight) px", value: $model.value.scrollMaxHeight, in: 1_000...200_000, step: 5_000)
                Text("範囲を選ぶと撮り始めます。ゆっくりスクロールして、終わったら「完了」を押します。自動ではスクロールしません。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SaveTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("保存先") {
                HStack {
                    Text(Exporter.saveDirectory(model.value).path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("選ぶ…") { chooseFolder() }
                    if !model.value.saveDirectoryPath.isEmpty {
                        Button("デスクトップに戻す") { model.value.saveDirectoryPath = "" }
                    }
                }
            }
            Section("ファイル名") {
                TextField("決まり", text: $model.value.filenameTemplate)
                Text("例: \(FilenameTemplate.make(template: model.value.filenameTemplate, date: Date())).\(model.value.imageFormat.fileExtension)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("{yyyy} 年、{MM} 月、{dd} 日、{HH} 時、{mm} 分、{ss} 秒、{n} 番号")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("形式") {
                Picker("形式", selection: $model.value.imageFormat) {
                    ForEach(ImageFormat.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if model.value.imageFormat == .jpeg {
                    Slider(value: $model.value.jpegQuality, in: 0.3...1) {
                        Text("画質 \(Int(model.value.jpegQuality * 100))")
                    }
                }
            }
            Section("編集画面") {
                Toggle("保存したら閉じる", isOn: $model.value.closeEditorAfterSave)
                Toggle("コピーしたら閉じる", isOn: $model.value.closeEditorAfterCopy)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Exporter.saveDirectory(model.value)
        if panel.runModal() == .OK, let url = panel.url {
            model.value.saveDirectoryPath = url.path
        }
    }
}

private struct EditTab: View {
    @ObservedObject var model: SettingsModel

    private var colorBinding: Binding<Color> {
        Binding(
            get: { model.value.annotationColor.swiftUIColor },
            set: { model.value.annotationColor = RGBAColor(nsColor: NSColor($0)) }
        )
    }

    var body: some View {
        Form {
            Section("注釈の最初の見た目") {
                ColorPicker("色", selection: colorBinding, supportsOpacity: false)
                Stepper("線の太さ: \(Int(model.value.lineWidth)) pt", value: $model.value.lineWidth, in: 1...20)
                Stepper("文字の大きさ: \(Int(model.value.fontSize)) pt", value: $model.value.fontSize, in: 8...96, step: 2)
                Toggle("手書き風", isOn: $model.value.handDrawn)
            }
            Section("表示") {
                Picker("大きさの単位", selection: $model.value.sizeUnit) {
                    ForEach(SizeUnit.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("色の書き方", selection: $model.value.colorFormat) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            Section("文字の読み取り") {
                Toggle("改行を取り除く", isOn: $model.value.ocrRemoveLineBreaks)
                Text("日本語・英語・中国語・韓国語を読み取ります。QR コードも読み取ります（中身はコピーするだけで、開きません）。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - ショートカットの入力欄

struct ShortcutField: NSViewRepresentable {
    @Binding var shortcut: KeyShortcut?

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        view.shortcut = shortcut
        view.onChange = { shortcut = $0 }
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        if view.shortcut != shortcut {
            view.shortcut = shortcut
        }
        view.onChange = { shortcut = $0 }
    }
}

/// クリックしてからキーを押すと、そのショートカットを覚える。
/// ⌫ で「なし」、esc で取り消し。⌘・⌃・⌥ のどれかを含むか、F キーが必要。
final class ShortcutRecorderView: NSView {
    var shortcut: KeyShortcut? {
        didSet { updateLabel() }
    }
    var onChange: ((KeyShortcut?) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var recording = false {
        didSet {
            guard recording != oldValue else { return }
            if recording {
                HotKeyCenter.shared.suspend()
            } else {
                HotKeyCenter.shared.resume()
            }
            updateLabel()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        updateLabel()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 150, height: 24)
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        recording = true
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLabel()
    }

    private func updateLabel() {
        if recording {
            label.stringValue = "キーを押してください…"
            label.textColor = .secondaryLabelColor
        } else if let shortcut {
            label.stringValue = shortcut.displayString
            label.textColor = .labelColor
        } else {
            label.stringValue = "クリックして設定"
            label.textColor = .tertiaryLabelColor
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = (recording ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        record(event)
    }

    private func record(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {  // esc
            finish()
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117) && mods.isEmpty {  // ⌫ / ⌦
            shortcut = nil
            onChange?(nil)
            finish()
            return
        }
        let hasStrongModifier = mods.contains(.command) || mods.contains(.control) || mods.contains(.option)
        guard hasStrongModifier || ShortcutRecorderView.functionKeys[event.keyCode] != nil else {
            NSSound.beep()
            return
        }
        var carbon: UInt32 = 0
        if mods.contains(.command) { carbon |= KeyShortcut.commandFlag }
        if mods.contains(.shift) { carbon |= KeyShortcut.shiftFlag }
        if mods.contains(.option) { carbon |= KeyShortcut.optionFlag }
        if mods.contains(.control) { carbon |= KeyShortcut.controlFlag }
        let recorded = KeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbon, key: ShortcutRecorderView.keyName(for: event))
        shortcut = recorded
        onChange?(recorded)
        finish()
    }

    private func finish() {
        recording = false
        window?.makeFirstResponder(nil)
    }

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    private static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    static func keyName(for event: NSEvent) -> String {
        if let name = functionKeys[event.keyCode] ?? specialKeys[event.keyCode] {
            return name
        }
        let chars = event.charactersIgnoringModifiers ?? ""
        return chars.isEmpty ? "#\(event.keyCode)" : chars.uppercased()
    }
}
