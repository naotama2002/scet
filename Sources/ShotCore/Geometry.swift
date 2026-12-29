import Foundation
import CoreGraphics

public enum Geometry {
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// a を起点に、b の方向へ正方形にした矩形。
    public static func squareRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        let side = max(abs(b.x - a.x), abs(b.y - a.y))
        let x = b.x >= a.x ? a.x : a.x - side
        let y = b.y >= a.y ? a.y : a.y - side
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// 端を整数にそろえる（画素の境目に合わせる）。
    public static func integral(_ r: CGRect) -> CGRect {
        let x0 = r.minX.rounded(), y0 = r.minY.rounded()
        let x1 = r.maxX.rounded(), y1 = r.maxY.rounded()
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    public static func clamp(_ r: CGRect, to bounds: CGRect) -> CGRect {
        let i = r.intersection(bounds)
        return i.isNull ? .zero : i
    }

    public static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    public static func boundingBox(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 点から線分までの距離。
    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return distance(p, a) }
        var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2
        t = min(max(t, 0), 1)
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    /// 2次ベジェ曲線上の点。
    public static func quadPoint(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * a.x + 2 * u * t * c.x + t * t * b.x,
            y: u * u * a.y + 2 * u * t * c.y + t * t * b.y
        )
    }

    /// 曲線を通る点 m（t = 0.5）から制御点を求める。ドラッグした点を曲線が通るようにするため。
    public static func controlPoint(passingThrough m: CGPoint, from a: CGPoint, to b: CGPoint) -> CGPoint {
        CGPoint(x: 2 * m.x - (a.x + b.x) / 2, y: 2 * m.y - (a.y + b.y) / 2)
    }

    /// 曲線の中点（t = 0.5）。
    public static func curveMidpoint(_ a: CGPoint, _ c: CGPoint?, _ b: CGPoint) -> CGPoint {
        guard let c else { return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        return quadPoint(a, c, b, t: 0.5)
    }

    /// なぞった点を間引く（Ramer–Douglas–Peucker）。
    public static func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var maxDist: CGFloat = 0
        var index = 0
        let first = points[0], last = points[points.count - 1]
        for i in 1..<(points.count - 1) {
            let d = distance(from: points[i], toSegment: first, last)
            if d > maxDist {
                maxDist = d
                index = i
            }
        }
        if maxDist > tolerance {
            let left = simplify(Array(points[0...index]), tolerance: tolerance)
            let right = simplify(Array(points[index...]), tolerance: tolerance)
            return Array(left.dropLast()) + right
        }
        return [first, last]
    }
}
