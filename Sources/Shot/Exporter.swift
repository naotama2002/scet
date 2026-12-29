import AppKit
import UniformTypeIdentifiers
import ShotCore

/// コピー・保存・印刷。
enum Exporter {
    static func copy(_ image: CGImage, pixelsPerPoint: CGFloat) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let nsImage = ImageUtils.nsImage(image, pixelsPerPoint: pixelsPerPoint)
        var items: [NSPasteboard.PasteboardType: Data] = [:]
        if let png = ImageUtils.encode(image, format: .png, pixelsPerPoint: pixelsPerPoint) {
            items[.png] = png
        }
        if let tiff = nsImage.tiffRepresentation {
            items[.tiff] = tiff
        }
        pb.declareTypes(Array(items.keys), owner: nil)
        for (type, data) in items {
            pb.setData(data, forType: type)
        }
    }

    static func copyText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func saveDirectory(_ settings: ShotSettings) -> URL {
        if !settings.saveDirectoryPath.isEmpty {
            return URL(fileURLWithPath: (settings.saveDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// 設定のフォルダに、ファイル名の決まりで保存する。
    @discardableResult
    static func save(_ image: CGImage, pixelsPerPoint: CGFloat, settings: ShotSettings) -> URL? {
        let dir = saveDirectory(settings)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            HUD.show("保存先のフォルダを作れません: \(dir.path)")
            return nil
        }
        let base = FilenameTemplate.make(template: settings.filenameTemplate, date: Date())
        let url = FilenameTemplate.uniqueURL(directory: dir, baseName: base, fileExtension: settings.imageFormat.fileExtension) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        return write(image, to: url, format: settings.imageFormat, pixelsPerPoint: pixelsPerPoint, quality: settings.jpegQuality) ? url : nil
    }

    static func saveAs(_ image: CGImage, pixelsPerPoint: CGFloat, settings: ShotSettings, window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.directoryURL = saveDirectory(settings)
        panel.nameFieldStringValue = FilenameTemplate.make(template: settings.filenameTemplate, date: Date()) + "." + settings.imageFormat.fileExtension
        panel.canCreateDirectories = true
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let format: ImageFormat = ["jpg", "jpeg"].contains(url.pathExtension.lowercased()) ? .jpeg : .png
            if write(image, to: url, format: format, pixelsPerPoint: pixelsPerPoint, quality: settings.jpegQuality) {
                HUD.show("保存しました: \(url.lastPathComponent)")
            }
        }
        NSApp.activate()
        if let window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    static func write(_ image: CGImage, to url: URL, format: ImageFormat, pixelsPerPoint: CGFloat, quality: Double) -> Bool {
        guard let data = ImageUtils.encode(image, format: format, pixelsPerPoint: pixelsPerPoint, jpegQuality: quality) else {
            HUD.show("画像を書き出せませんでした")
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            HUD.show("保存できませんでした: \(error.localizedDescription)")
            return false
        }
    }

    static func print(_ image: CGImage, pixelsPerPoint: CGFloat) {
        let nsImage = ImageUtils.nsImage(image, pixelsPerPoint: pixelsPerPoint)
        let view = NSImageView(frame: CGRect(origin: .zero, size: nsImage.size))
        view.image = nsImage
        view.imageScaling = .scaleProportionallyDown
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.orientation = nsImage.size.width > nsImage.size.height ? .landscape : .portrait
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        NSApp.activate()
        op.run()
    }

    static func openImagePanel() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .bmp, .image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        NSApp.activate()
        return panel.runModal() == .OK ? panel.urls : []
    }
}
