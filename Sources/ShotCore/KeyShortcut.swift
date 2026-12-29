import Foundation

/// グローバルショートカット。Carbon のキーコードと修飾キーで持つ。
public struct KeyShortcut: Codable, Equatable, Hashable, Sendable {
    public static let commandFlag: UInt32 = 0x0100
    public static let shiftFlag: UInt32 = 0x0200
    public static let optionFlag: UInt32 = 0x0800
    public static let controlFlag: UInt32 = 0x1000

    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    /// 画面に出すキー名（"2" など）。
    public var key: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.key = key
    }

    public var displayString: String {
        var s = ""
        if carbonModifiers & KeyShortcut.controlFlag != 0 { s += "⌃" }
        if carbonModifiers & KeyShortcut.optionFlag != 0 { s += "⌥" }
        if carbonModifiers & KeyShortcut.shiftFlag != 0 { s += "⇧" }
        if carbonModifiers & KeyShortcut.commandFlag != 0 { s += "⌘" }
        return s + key
    }

    /// 範囲を撮る既定（⌥⇧2）。2 のキーコードは 19。
    /// macOS の ⌘⇧3/4/5 とぶつからないように ⌥⇧ にしている。
    public static let defaultArea = KeyShortcut(keyCode: 19, carbonModifiers: optionFlag | shiftFlag, key: "2")
    /// 全画面を撮る既定（⌥⇧1）。1 のキーコードは 18。
    public static let defaultFullscreen = KeyShortcut(keyCode: 18, carbonModifiers: optionFlag | shiftFlag, key: "1")
    /// 範囲を選んで文字をコピーする既定（⌥⇧O）。O のキーコードは 31。
    public static let defaultTextRecognition = KeyShortcut(keyCode: 31, carbonModifiers: optionFlag | shiftFlag, key: "O")
}
