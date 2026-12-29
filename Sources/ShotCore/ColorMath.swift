import Foundation

/// 0〜1 の sRGB の色。
public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 0〜255 の値から作る。
    public init(r8: Int, g8: Int, b8: Int, a8: Int = 255) {
        self.init(red: Double(r8) / 255, green: Double(g8) / 255, blue: Double(b8) / 255, alpha: Double(a8) / 255)
    }

    public static let red = RGBAColor(r8: 0xFF, g8: 0x3B, b8: 0x30)
    public static let orange = RGBAColor(r8: 0xFF, g8: 0x95, b8: 0x00)
    public static let yellow = RGBAColor(r8: 0xFF, g8: 0xCC, b8: 0x00)
    public static let green = RGBAColor(r8: 0x34, g8: 0xC7, b8: 0x59)
    public static let blue = RGBAColor(r8: 0x00, g8: 0x7A, b8: 0xFF)
    public static let purple = RGBAColor(r8: 0xAF, g8: 0x52, b8: 0xDE)
    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)

    /// 注釈の色の候補。
    public static let palette: [RGBAColor] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]

    public var r8: Int { ColorMath.to8(red) }
    public var g8: Int { ColorMath.to8(green) }
    public var b8: Int { ColorMath.to8(blue) }

    /// 背景に置いたとき読みやすい文字色（白か黒）。
    public var contrastingTextColor: RGBAColor {
        ColorMath.relativeLuminance(self) > 0.4 ? .black : .white
    }

    public func withAlpha(_ alpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

/// 色の書き方。
public enum ColorFormat: String, Codable, CaseIterable, Sendable {
    case hex
    case rgb
    case hsl
    case oklch

    public var label: String {
        switch self {
        case .hex: return "HEX"
        case .rgb: return "RGB"
        case .hsl: return "HSL"
        case .oklch: return "OKLCH"
        }
    }
}

public enum ColorMath {
    static func to8(_ v: Double) -> Int {
        Int((min(max(v, 0), 1) * 255).rounded())
    }

    // MARK: - 書式

    public static func string(_ c: RGBAColor, format: ColorFormat) -> String {
        switch format {
        case .hex:
            return hex(c)
        case .rgb:
            return "rgb(\(c.r8), \(c.g8), \(c.b8))"
        case .hsl:
            let (h, s, l) = hsl(c)
            return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        case .oklch:
            let (l, ch, h) = oklch(c)
            return String(format: "oklch(%.1f%% %.3f %.1f)", l * 100, ch, h)
        }
    }

    public static func hex(_ c: RGBAColor) -> String {
        String(format: "#%02X%02X%02X", c.r8, c.g8, c.b8)
    }

    /// "#RRGGBB" / "RRGGBB" / "#RGB" を読む。
    public static func parseHex(_ text: String) -> RGBAColor? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 {
            s = s.map { "\($0)\($0)" }.joined()
        }
        guard s.count == 6, let value = Int(s, radix: 16) else { return nil }
        return RGBAColor(r8: (value >> 16) & 0xFF, g8: (value >> 8) & 0xFF, b8: value & 0xFF)
    }

    // MARK: - HSL

    /// 色相（度）、彩度、明度（0〜1）。
    public static func hsl(_ c: RGBAColor) -> (Double, Double, Double) {
        let r = c.red, g = c.green, b = c.blue
        let maxV = max(r, g, b), minV = min(r, g, b)
        let l = (maxV + minV) / 2
        let d = maxV - minV
        guard d > 1e-9 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        if maxV == r {
            h = (g - b) / d + (g < b ? 6 : 0)
        } else if maxV == g {
            h = (b - r) / d + 2
        } else {
            h = (r - g) / d + 4
        }
        h *= 60
        return (h, s, l)
    }

    // MARK: - OKLCH

    static func linear(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// OKLab（Björn Ottosson の式）。
    public static func oklab(_ c: RGBAColor) -> (Double, Double, Double) {
        let r = linear(c.red), g = linear(c.green), b = linear(c.blue)
        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
        let l_ = cbrt(l), m_ = cbrt(m), s_ = cbrt(s)
        return (
            0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        )
    }

    /// 明度（0〜1）、彩度、色相（度）。
    public static func oklch(_ c: RGBAColor) -> (Double, Double, Double) {
        let (l, a, b) = oklab(c)
        let chroma = sqrt(a * a + b * b)
        var hue = atan2(b, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        if chroma < 0.0005 { hue = 0 }
        return (l, chroma, hue)
    }

    // MARK: - コントラスト

    /// WCAG 2.x の相対輝度。
    public static func relativeLuminance(_ c: RGBAColor) -> Double {
        0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
    }

    /// WCAG 2.x のコントラスト比（1〜21）。
    public static func contrastRatio(_ a: RGBAColor, _ b: RGBAColor) -> Double {
        let la = relativeLuminance(a), lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// WCAG 2.x の判定。
    public struct WCAGResult: Equatable, Sendable {
        public var ratio: Double
        public var aaNormal: Bool
        public var aaLarge: Bool
        public var aaaNormal: Bool
        public var aaaLarge: Bool
    }

    public static func wcag(text: RGBAColor, background: RGBAColor) -> WCAGResult {
        let r = contrastRatio(text, background)
        return WCAGResult(ratio: r, aaNormal: r >= 4.5, aaLarge: r >= 3, aaaNormal: r >= 7, aaaLarge: r >= 4.5)
    }

    /// APCA（0.0.98G-4g の定数）の Lc 値。文字色と背景色の順番で意味が変わる。
    /// 正の値は「明るい背景に暗い文字」、負の値は「暗い背景に明るい文字」。
    public static func apcaContrast(text: RGBAColor, background: RGBAColor) -> Double {
        func y(_ c: RGBAColor) -> Double {
            let r = pow(c.red, 2.4), g = pow(c.green, 2.4), b = pow(c.blue, 2.4)
            return 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        }
        let blkThrs = 0.022, blkClmp = 1.414
        func clamp(_ v: Double) -> Double { v > blkThrs ? v : v + pow(blkThrs - v, blkClmp) }
        let txtY = clamp(y(text))
        let bgY = clamp(y(background))
        guard abs(bgY - txtY) >= 0.0005 else { return 0 }
        var output: Double
        if bgY > txtY {
            let sapc = (pow(bgY, 0.56) - pow(txtY, 0.57)) * 1.14
            output = sapc < 0.1 ? 0 : sapc - 0.027
        } else {
            let sapc = (pow(bgY, 0.65) - pow(txtY, 0.62)) * 1.14
            output = sapc > -0.1 ? 0 : sapc + 0.027
        }
        return output * 100
    }

    /// 平均の色。
    public static func average(_ colors: [RGBAColor]) -> RGBAColor? {
        guard !colors.isEmpty else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0
        for c in colors {
            r += c.red; g += c.green; b += c.blue; a += c.alpha
        }
        let n = Double(colors.count)
        return RGBAColor(red: r / n, green: g / n, blue: b / n, alpha: a / n)
    }
}
