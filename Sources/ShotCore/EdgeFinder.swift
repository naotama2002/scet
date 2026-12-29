import Foundation

/// 定規と「範囲の自動調整」のための、色の変わり目を探す処理。
public enum EdgeFinder {
    /// ある点から上下左右に、色が変わるところまでの距離（画素）。
    public struct Extents: Equatable, Sendable {
        public var left: Int
        public var right: Int
        public var up: Int
        public var down: Int

        public var width: Int { left + right + 1 }
        public var height: Int { up + down + 1 }
    }

    /// tolerance: 色の差（0〜255）がこれを超えたら変わり目とみなす。
    public static func extents(in buffer: PixelBuffer, x: Int, y: Int, tolerance: Int = 12) -> Extents? {
        guard buffer.contains(x, y) else { return nil }
        let origin = buffer.offset(x, y)
        func walk(dx: Int, dy: Int) -> Int {
            var n = 0
            var cx = x + dx, cy = y + dy
            while buffer.contains(cx, cy) {
                if buffer.difference(origin, buffer.offset(cx, cy)) > tolerance { break }
                n += 1
                cx += dx
                cy += dy
            }
            return n
        }
        return Extents(left: walk(dx: -1, dy: 0), right: walk(dx: 1, dy: 0), up: walk(dx: 0, dy: -1), down: walk(dx: 0, dy: 1))
    }

    /// 矩形の外側の、まわりと同じ色の帯を削って中身にぴったり合わせる。
    /// 戻り値は (x, y, width, height)。中身が見つからなければ nil。
    public static func trim(in buffer: PixelBuffer, x: Int, y: Int, width w: Int, height h: Int, tolerance: Int = 12) -> (Int, Int, Int, Int)? {
        var x0 = max(0, x), y0 = max(0, y)
        var x1 = min(buffer.width, x + w) - 1, y1 = min(buffer.height, y + h) - 1
        guard x1 >= x0, y1 >= y0 else { return nil }
        let bg = buffer.offset(x0, y0)

        func rowIsBackground(_ yy: Int) -> Bool {
            for xx in x0...x1 where buffer.difference(bg, buffer.offset(xx, yy)) > tolerance { return false }
            return true
        }
        func columnIsBackground(_ xx: Int) -> Bool {
            for yy in y0...y1 where buffer.difference(bg, buffer.offset(xx, yy)) > tolerance { return false }
            return true
        }
        while y0 <= y1 && rowIsBackground(y0) { y0 += 1 }
        while y1 >= y0 && rowIsBackground(y1) { y1 -= 1 }
        guard y0 <= y1 else { return nil }
        while x0 <= x1 && columnIsBackground(x0) { x0 += 1 }
        while x1 >= x0 && columnIsBackground(x1) { x1 -= 1 }
        guard x0 <= x1 else { return nil }
        return (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }
}
