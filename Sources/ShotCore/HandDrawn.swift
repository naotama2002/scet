import Foundation
import CoreGraphics

/// 手書き風に見せるための、決まった揺らぎ（同じ注釈なら毎回同じ形になる）。
public struct WobbleGenerator {
    private var state: UInt64

    public init(seed: UUID) {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        let bytes: [UInt8] = withUnsafeBytes(of: seed.uuid) { Array($0) }
        for b in bytes {
            h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3
        }
        state = h == 0 ? 1 : h
    }

    /// -1〜1 の値。
    public mutating func next() -> CGFloat {
        // xorshift64*
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let v = state &* 0x2545_F491_4F6C_DD1D
        return CGFloat(Double(v >> 11) / Double(1 << 53)) * 2 - 1
    }

    /// 線分を、少し揺れた点の並びにする。
    public mutating func wobblyLine(from a: CGPoint, to b: CGPoint, amount: CGFloat) -> [CGPoint] {
        let length = Geometry.distance(a, b)
        let steps = max(2, Int(length / 24))
        let nx = -(b.y - a.y) / max(length, 1), ny = (b.x - a.x) / max(length, 1)
        var pts: [CGPoint] = []
        // 両端も少しはみ出させる。
        let overshoot = amount * 0.6 * next()
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let base = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            let w = (i == 0 || i == steps) ? overshoot : amount * next() * 0.5
            pts.append(CGPoint(x: base.x + nx * w, y: base.y + ny * w))
        }
        return pts
    }

    /// 楕円を、少し揺れて端が重なる点の並びにする。
    public mutating func wobblyEllipse(in rect: CGRect, amount: CGFloat) -> [CGPoint] {
        let cx = rect.midX, cy = rect.midY
        let rx = rect.width / 2, ry = rect.height / 2
        let count = 36
        let startAngle = Double(next()) * .pi
        let extra = 0.15 + 0.1 * Double(next())
        var pts: [CGPoint] = []
        for i in 0...count {
            let t = Double(i) / Double(count)
            let angle = startAngle + t * (2 * .pi + extra)
            let w = 1 + amount / max(rx, ry, 1) * next() * 0.6
            pts.append(CGPoint(x: cx + rx * CGFloat(cos(angle)) * w, y: cy + ry * CGFloat(sin(angle)) * w))
        }
        return pts
    }
}
