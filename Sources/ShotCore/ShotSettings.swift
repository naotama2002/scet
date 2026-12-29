import Foundation

/// 撮ったあとにすること。
public enum AfterCaptureAction: String, Codable, CaseIterable, Sendable {
    case editor
    case thumbnail
    case copy
    case save

    public var label: String {
        switch self {
        case .editor: return "編集画面を開く"
        case .thumbnail: return "小さなプレビューを出す"
        case .copy: return "クリップボードにコピーするだけ"
        case .save: return "保存するだけ"
        }
    }
}

/// ウィンドウを撮るときの背景。
public enum WindowBackground: String, Codable, CaseIterable, Sendable {
    case shadow
    case trimmed
    case solid
    case wallpaper

    public var label: String {
        switch self {
        case .shadow: return "影付き（透明の背景）"
        case .trimmed: return "影なし"
        case .solid: return "影付き（単色の背景）"
        case .wallpaper: return "影付き（壁紙の背景）"
        }
    }
}

/// 保存する形式。
public enum ImageFormat: String, Codable, CaseIterable, Sendable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    public var label: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        }
    }
}

/// 大きさの表し方。
public enum SizeUnit: String, Codable, CaseIterable, Sendable {
    /// 画面上の大きさ（Retina では実際の画素の半分）。
    case logical
    /// 実際の画素数。
    case physical

    public var label: String {
        switch self {
        case .logical: return "ポイント（画面上の大きさ）"
        case .physical: return "ピクセル（実際の画素）"
        }
    }
}

/// 設定。保存されていない項目は既定値になる。
public struct ShotSettings: Codable, Equatable, Sendable {
    public static let storageKey = "Shot.settings.v1"

    // ショートカット
    public var areaShortcut: KeyShortcut? = .defaultArea
    public var fullscreenShortcut: KeyShortcut? = .defaultFullscreen
    public var windowShortcut: KeyShortcut?
    public var scrollingShortcut: KeyShortcut?
    public var textRecognitionShortcut: KeyShortcut? = .defaultTextRecognition
    public var delayedShortcut: KeyShortcut?
    public var repeatAreaShortcut: KeyShortcut?
    public var colorPickerShortcut: KeyShortcut?

    // 撮影
    public var afterCapture: AfterCaptureAction = .editor
    public var alsoCopyToClipboard: Bool = false
    /// 範囲を選んで指を離したらすぐ撮る。オフなら Enter で確定するまで調整できる。
    public var captureOnMouseUp: Bool = true
    public var delaySeconds: Int = 3
    public var windowBackground: WindowBackground = .shadow
    public var windowBackgroundColor: RGBAColor = .white
    public var scrollMaxHeight: Int = 20_000
    public var showCursor: Bool = false

    // 保存
    public var saveDirectoryPath: String = ""
    public var filenameTemplate: String = FilenameTemplate.defaultTemplate
    public var imageFormat: ImageFormat = .png
    public var jpegQuality: Double = 0.9
    public var closeEditorAfterSave: Bool = false
    public var closeEditorAfterCopy: Bool = false

    // 表示
    public var sizeUnit: SizeUnit = .logical
    public var colorFormat: ColorFormat = .hex
    public var showMenuBarIcon: Bool = true
    public var thumbnailSeconds: Int = 6

    // 注釈の既定
    public var annotationColor: RGBAColor = .red
    public var lineWidth: Double = 4
    public var fontSize: Double = 24
    public var handDrawn: Bool = false

    // 文字認識
    public var ocrRemoveLineBreaks: Bool = false

    // そのほか
    public var recentCount: Int = 20
    public var acceptURLScheme: Bool = false

    enum CodingKeys: String, CodingKey {
        case areaShortcut
        case fullscreenShortcut
        case windowShortcut
        case scrollingShortcut
        case textRecognitionShortcut
        case delayedShortcut
        case repeatAreaShortcut
        case colorPickerShortcut
        case afterCapture
        case alsoCopyToClipboard
        case captureOnMouseUp
        case delaySeconds
        case windowBackground
        case windowBackgroundColor
        case scrollMaxHeight
        case showCursor
        case saveDirectoryPath
        case filenameTemplate
        case imageFormat
        case jpegQuality
        case closeEditorAfterSave
        case closeEditorAfterCopy
        case sizeUnit
        case colorFormat
        case showMenuBarIcon
        case thumbnailSeconds
        case annotationColor
        case lineWidth
        case fontSize
        case handDrawn
        case ocrRemoveLineBreaks
        case recentCount
        case acceptURLScheme
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        // 項目が増えても、古い保存データを読めるようにする。
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ShotSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        func opt(_ key: CodingKeys, _ fallback: KeyShortcut?) -> KeyShortcut? {
            if c.contains(key) {
                return (try? c.decodeIfPresent(KeyShortcut.self, forKey: key)) ?? nil
            }
            return fallback
        }
        areaShortcut = opt(.areaShortcut, d.areaShortcut)
        fullscreenShortcut = opt(.fullscreenShortcut, d.fullscreenShortcut)
        windowShortcut = opt(.windowShortcut, d.windowShortcut)
        scrollingShortcut = opt(.scrollingShortcut, d.scrollingShortcut)
        textRecognitionShortcut = opt(.textRecognitionShortcut, d.textRecognitionShortcut)
        delayedShortcut = opt(.delayedShortcut, d.delayedShortcut)
        repeatAreaShortcut = opt(.repeatAreaShortcut, d.repeatAreaShortcut)
        colorPickerShortcut = opt(.colorPickerShortcut, d.colorPickerShortcut)
        afterCapture = v(.afterCapture, d.afterCapture)
        alsoCopyToClipboard = v(.alsoCopyToClipboard, d.alsoCopyToClipboard)
        captureOnMouseUp = v(.captureOnMouseUp, d.captureOnMouseUp)
        delaySeconds = v(.delaySeconds, d.delaySeconds)
        windowBackground = v(.windowBackground, d.windowBackground)
        windowBackgroundColor = v(.windowBackgroundColor, d.windowBackgroundColor)
        scrollMaxHeight = v(.scrollMaxHeight, d.scrollMaxHeight)
        showCursor = v(.showCursor, d.showCursor)
        saveDirectoryPath = v(.saveDirectoryPath, d.saveDirectoryPath)
        filenameTemplate = v(.filenameTemplate, d.filenameTemplate)
        imageFormat = v(.imageFormat, d.imageFormat)
        jpegQuality = v(.jpegQuality, d.jpegQuality)
        closeEditorAfterSave = v(.closeEditorAfterSave, d.closeEditorAfterSave)
        closeEditorAfterCopy = v(.closeEditorAfterCopy, d.closeEditorAfterCopy)
        sizeUnit = v(.sizeUnit, d.sizeUnit)
        colorFormat = v(.colorFormat, d.colorFormat)
        showMenuBarIcon = v(.showMenuBarIcon, d.showMenuBarIcon)
        thumbnailSeconds = v(.thumbnailSeconds, d.thumbnailSeconds)
        annotationColor = v(.annotationColor, d.annotationColor)
        lineWidth = v(.lineWidth, d.lineWidth)
        fontSize = v(.fontSize, d.fontSize)
        handDrawn = v(.handDrawn, d.handDrawn)
        ocrRemoveLineBreaks = v(.ocrRemoveLineBreaks, d.ocrRemoveLineBreaks)
        recentCount = v(.recentCount, d.recentCount)
        acceptURLScheme = v(.acceptURLScheme, d.acceptURLScheme)
    }


    public func encode(to encoder: Encoder) throws {
        // ショートカットは「なし」も null として書く（読み込みで既定値に戻らないように）。
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(areaShortcut, forKey: .areaShortcut)
        try c.encode(fullscreenShortcut, forKey: .fullscreenShortcut)
        try c.encode(windowShortcut, forKey: .windowShortcut)
        try c.encode(scrollingShortcut, forKey: .scrollingShortcut)
        try c.encode(textRecognitionShortcut, forKey: .textRecognitionShortcut)
        try c.encode(delayedShortcut, forKey: .delayedShortcut)
        try c.encode(repeatAreaShortcut, forKey: .repeatAreaShortcut)
        try c.encode(colorPickerShortcut, forKey: .colorPickerShortcut)
        try c.encode(afterCapture, forKey: .afterCapture)
        try c.encode(alsoCopyToClipboard, forKey: .alsoCopyToClipboard)
        try c.encode(captureOnMouseUp, forKey: .captureOnMouseUp)
        try c.encode(delaySeconds, forKey: .delaySeconds)
        try c.encode(windowBackground, forKey: .windowBackground)
        try c.encode(windowBackgroundColor, forKey: .windowBackgroundColor)
        try c.encode(scrollMaxHeight, forKey: .scrollMaxHeight)
        try c.encode(showCursor, forKey: .showCursor)
        try c.encode(saveDirectoryPath, forKey: .saveDirectoryPath)
        try c.encode(filenameTemplate, forKey: .filenameTemplate)
        try c.encode(imageFormat, forKey: .imageFormat)
        try c.encode(jpegQuality, forKey: .jpegQuality)
        try c.encode(closeEditorAfterSave, forKey: .closeEditorAfterSave)
        try c.encode(closeEditorAfterCopy, forKey: .closeEditorAfterCopy)
        try c.encode(sizeUnit, forKey: .sizeUnit)
        try c.encode(colorFormat, forKey: .colorFormat)
        try c.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
        try c.encode(thumbnailSeconds, forKey: .thumbnailSeconds)
        try c.encode(annotationColor, forKey: .annotationColor)
        try c.encode(lineWidth, forKey: .lineWidth)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(handDrawn, forKey: .handDrawn)
        try c.encode(ocrRemoveLineBreaks, forKey: .ocrRemoveLineBreaks)
        try c.encode(recentCount, forKey: .recentCount)
        try c.encode(acceptURLScheme, forKey: .acceptURLScheme)
    }

    public static func load(from defaults: UserDefaults) -> ShotSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(ShotSettings.self, from: data)
        else { return ShotSettings() }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: ShotSettings.storageKey)
        }
    }

    /// 長いスクロール撮影の上限（Shottr と同じく 200,000 まで）。
    public var clampedScrollMaxHeight: Int {
        min(max(scrollMaxHeight, 1_000), 200_000)
    }
}
