import Foundation

/// RGBA 8bit の画素の並び（左上から右へ、行ごと）。
public struct PixelBuffer: Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let data: [UInt8]

    public init(width: Int, height: Int, bytesPerRow: Int? = nil, data: [UInt8]) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow ?? width * 4
        self.data = data
    }

    /// 同じ色で塗った画像（テスト用）。
    public init(width: Int, height: Int, fill: (Int, Int) -> (UInt8, UInt8, UInt8)) {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = fill(x, y)
                let i = (y * width + x) * 4
                bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b
            }
        }
        self.init(width: width, height: height, data: bytes)
    }

    @inline(__always)
    public func offset(_ x: Int, _ y: Int) -> Int {
        y * bytesPerRow + x * 4
    }

    public func contains(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && y >= 0 && x < width && y < height
    }

    public func color(_ x: Int, _ y: Int) -> RGBAColor? {
        guard contains(x, y) else { return nil }
        let i = offset(x, y)
        return RGBAColor(r8: Int(data[i]), g8: Int(data[i + 1]), b8: Int(data[i + 2]), a8: Int(data[i + 3]))
    }

    /// 矩形の平均の色。
    public func averageColor(x: Int, y: Int, width w: Int, height h: Int) -> RGBAColor? {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(width, x + w), y1 = min(height, y + h)
        guard x1 > x0, y1 > y0 else { return nil }
        var r = 0, g = 0, b = 0, a = 0
        for yy in y0..<y1 {
            for xx in x0..<x1 {
                let i = offset(xx, yy)
                r += Int(data[i]); g += Int(data[i + 1]); b += Int(data[i + 2]); a += Int(data[i + 3])
            }
        }
        let n = (x1 - x0) * (y1 - y0)
        return RGBAColor(r8: r / n, g8: g / n, b8: b / n, a8: a / n)
    }

    /// 矩形の外周1画素の色の中央値。消しゴムの塗りつぶし色に使う。
    public func borderMedianColor(x: Int, y: Int, width w: Int, height h: Int) -> RGBAColor? {
        var rs: [Int] = [], gs: [Int] = [], bs: [Int] = []
        func add(_ xx: Int, _ yy: Int) {
            guard contains(xx, yy) else { return }
            let i = offset(xx, yy)
            rs.append(Int(data[i])); gs.append(Int(data[i + 1])); bs.append(Int(data[i + 2]))
        }
        let x0 = x - 1, y0 = y - 1, x1 = x + w, y1 = y + h
        guard x1 > x0, y1 > y0 else { return nil }
        for xx in x0...x1 {
            add(xx, y0)
            add(xx, y1)
        }
        if y1 - 1 >= y0 + 1 {
            for yy in (y0 + 1)...(y1 - 1) {
                add(x0, yy)
                add(x1, yy)
            }
        }
        guard !rs.isEmpty else { return nil }
        func median(_ v: [Int]) -> Int { v.sorted()[v.count / 2] }
        return RGBAColor(r8: median(rs), g8: median(gs), b8: median(bs))
    }

    /// 2つの画素の色の差（各チャンネルの差の最大）。
    @inline(__always)
    func difference(_ i: Int, _ j: Int) -> Int {
        max(abs(Int(data[i]) - Int(data[j])), abs(Int(data[i + 1]) - Int(data[j + 1])), abs(Int(data[i + 2]) - Int(data[j + 2])))
    }

    /// 1行ぶんのハッシュ（つなぎ合わせ用）。
    public func rowHash(_ y: Int, from x0: Int = 0, to x1: Int? = nil) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        let end = x1 ?? width
        var i = offset(x0, y)
        for _ in x0..<end {
            // 下位ビットの揺れを無視するため、少し丸める。
            h = (h ^ UInt64(data[i] >> 2)) &* 0x0000_0100_0000_01B3
            h = (h ^ UInt64(data[i + 1] >> 2)) &* 0x0000_0100_0000_01B3
            h = (h ^ UInt64(data[i + 2] >> 2)) &* 0x0000_0100_0000_01B3
            i += 4
        }
        return h
    }
}
