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
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)

        // 大きさは文字から自分で計算する（SwiftUI の fittingSize は複数行で大きくなりすぎることがある）。
        let maxTextWidth = min(480, visible.width - 80)
        let font = NSFont.systemFont(ofSize: 14, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let measured = (message as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph]
        )
        let textSize = CGSize(width: ceil(measured.width) + 2, height: ceil(measured.height))
        let size = CGSize(width: textSize.width + 36 + 12, height: textSize.height + 22 + 12)

        let hosting = NSHostingView(rootView: HUDView(message: message, textSize: textSize))
        hosting.sizingOptions = []   // 窓の大きさはこちらで決める
        panel.contentView = hosting
        // 画面の下のほう、中央。はみ出さないように画面の内側へ収める。
        var origin = CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 120)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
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
    let textSize: CGSize

    var body: some View {
        Text(message)
            .font(.system(size: 14, weight: .medium))
            .multilineTextAlignment(.center)
            .frame(width: textSize.width, height: textSize.height)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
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
