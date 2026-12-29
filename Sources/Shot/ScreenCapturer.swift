import AppKit
import ScreenCaptureKit

/// ScreenCaptureKit で画面やウィンドウを撮る。
enum ScreenCapturer {
    enum CaptureError: LocalizedError {
        case displayNotFound
        case windowNotFound

        var errorDescription: String? {
            switch self {
            case .displayNotFound: return "画面が見つかりません"
            case .windowNotFound: return "ウィンドウが見つかりません"
            }
        }
    }

    static func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    static func display(for screen: NSScreen, in content: SCShareableContent) -> SCDisplay? {
        content.displays.first { $0.displayID == screen.displayID }
    }

    /// このアプリ自身（写り込ませたくないとき用）。
    static func ownApplication(in content: SCShareableContent) -> SCRunningApplication? {
        let pid = ProcessInfo.processInfo.processIdentifier
        return content.applications.first { $0.processID == pid }
    }

    /// 画面全体、または一部（sourceRect は画面内のポイント、左上原点）を撮る。
    static func captureDisplay(
        _ display: SCDisplay,
        scale: CGFloat,
        content: SCShareableContent,
        sourceRect: CGRect? = nil,
        excludeSelf: Bool = false,
        showsCursor: Bool = false
    ) async throws -> CGImage {
        let filter: SCContentFilter
        if excludeSelf, let me = ownApplication(in: content) {
            filter = SCContentFilter(display: display, excludingApplications: [me], exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        let config = SCStreamConfiguration()
        let area = sourceRect ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
        if let sourceRect { config.sourceRect = sourceRect }
        config.width = max(1, Int((area.width * scale).rounded()))
        config.height = max(1, Int((area.height * scale).rounded()))
        config.showsCursor = showsCursor
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// ウィンドウひとつを、重なっているほかのウィンドウなしで撮る。
    static func captureWindow(_ window: SCWindow, includeShadow: Bool) async throws -> (CGImage, CGFloat) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        let rect = filter.contentRect
        config.width = max(1, Int((rect.width * scale).rounded()))
        config.height = max(1, Int((rect.height * scale).rounded()))
        config.ignoreShadowsSingleWindow = !includeShadow
        config.shouldBeOpaque = false
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, max(scale, 1))
    }

    /// 前面から順に並べた、撮れるウィンドウ（メニューバーや自分のウィンドウは除く）。
    static func orderedWindows(in content: SCShareableContent) -> [SCWindow] {
        let pid = ProcessInfo.processInfo.processIdentifier
        let candidates = content.windows.filter { w in
            w.isOnScreen && w.windowLayer == 0 && w.frame.width >= 20 && w.frame.height >= 20
                && w.owningApplication != nil && w.owningApplication?.processID != pid
        }
        // CGWindowList は前面から順に返す（中身は読まず、番号と順番だけ使う）。
        var order: [CGWindowID: Int] = [:]
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for (index, info) in list.enumerated() {
                if let number = info[kCGWindowNumber as String] as? NSNumber {
                    order[CGWindowID(number.uint32Value)] = index
                }
            }
        }
        return candidates.sorted { (order[$0.windowID] ?? Int.max) < (order[$1.windowID] ?? Int.max) }
    }
}
