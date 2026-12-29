import AppKit
import SwiftUI
import ShotCore

/// 画面の下のほうに短く出すお知らせ（通知センターは使わない）。
enum HUD {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ message: String, duration: TimeInterval = 1.8) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let hosting = NSHostingView(rootView: HUDView(message: message))
        panel.contentView = hosting
        let size = hosting.fittingSize
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrame(
                NSRect(x: frame.midX - size.width / 2, y: frame.minY + 120, width: size.width, height: size.height),
                display: true
            )
        }
        panel.orderFrontRegardless()

        hideWork?.cancel()
        let work = DispatchWorkItem { panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    static func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        // スクリーンショットに写り込まないようにする。
        panel.sharingType = .none
        return panel
    }
}

private struct HUDView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 14, weight: .medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            .frame(maxWidth: 520)
            .fixedSize(horizontal: false, vertical: true)
            .padding(6)
    }
}

extension RGBAColor {
    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? NSColor.black
        self.init(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent), alpha: Double(c.alphaComponent))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// 左上を原点とする全体の座標（CoreGraphics / ScreenCaptureKit と同じ）での位置。
    var cgFrame: CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    static var underMouse: NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    static func withDisplayID(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == id }
    }
}

/// 画面の文言でよく使う大きさの表記。
enum SizeText {
    static func string(widthPixels: CGFloat, heightPixels: CGFloat, pixelsPerPoint: CGFloat, unit: SizeUnit) -> String {
        switch unit {
        case .physical:
            return "\(Int(widthPixels.rounded())) × \(Int(heightPixels.rounded())) px"
        case .logical:
            let s = max(pixelsPerPoint, 1)
            return "\(Int((widthPixels / s).rounded())) × \(Int((heightPixels / s).rounded())) pt"
        }
    }

    static func length(_ pixels: CGFloat, pixelsPerPoint: CGFloat, unit: SizeUnit) -> String {
        switch unit {
        case .physical: return "\(Int(pixels.rounded()))"
        case .logical: return "\(Int((pixels / max(pixelsPerPoint, 1)).rounded()))"
        }
    }
}
