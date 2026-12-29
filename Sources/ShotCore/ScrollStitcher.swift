import Foundation

/// スクロール撮影で、少しずつずれた画像を縦につなぐ。
///
/// 前の画像と新しい画像を行ごとのハッシュで比べ、どれだけ動いたかを見つける。
/// 上下に固定された部分（ヘッダーなど）は、両方の画像で同じ位置に残るので比較から外す。
public struct ScrollStitcher {
    public enum Direction: Sendable {
        case none
        case down(Int)
        case up(Int)
    }

    /// 重なりとして最低限必要な行数。
    public var minimumOverlap: Int
    /// 一致とみなす割合。
    public var matchThreshold: Double

    public init(minimumOverlap: Int = 24, matchThreshold: Double = 0.97) {
        self.minimumOverlap = minimumOverlap
        self.matchThreshold = matchThreshold
    }

    /// 画像の各行のハッシュ。
    public static func rowHashes(_ buffer: PixelBuffer) -> [UInt64] {
        (0..<buffer.height).map { buffer.rowHash($0) }
    }

    /// 上下の固定部分の行数（両方の画像で同じ位置・同じ内容の行）。
    public static func fixedMargins(_ a: [UInt64], _ b: [UInt64]) -> (top: Int, bottom: Int) {
        let n = min(a.count, b.count)
        var top = 0
        while top < n && a[top] == b[top] { top += 1 }
        if top == n { return (n, 0) }
        var bottom = 0
        while bottom < n - top && a[a.count - 1 - bottom] == b[b.count - 1 - bottom] { bottom += 1 }
        return (top, bottom)
    }

    /// 前の画像 a に対して、新しい画像 b がどれだけ動いたか。
    public func offset(previous a: [UInt64], current b: [UInt64]) -> Direction {
        guard a.count == b.count, !a.isEmpty else { return .none }
        let margins = ScrollStitcher.fixedMargins(a, b)
        let lo = margins.top
        let hi = a.count - margins.bottom   // [lo, hi) が動く部分
        let h = hi - lo
        guard h > minimumOverlap else { return .none }

        var best = 0
        var bestScore = 0.0
        for s in 1..<(h - minimumOverlap + 1) {
            // 下へスクロール: a の [lo+s, hi) と b の [lo, hi-s) が同じ
            let down = score(a, lo + s, b, lo, h - s)
            if down > bestScore { bestScore = down; best = s }
            // 上へスクロール: a の [lo, hi-s) と b の [lo+s, hi) が同じ
            let up = score(a, lo, b, lo + s, h - s)
            if up > bestScore { bestScore = up; best = -s }
            if bestScore >= 0.999 { break }
        }
        guard bestScore >= matchThreshold else { return .none }
        if best > 0 { return .down(best) }
        if best < 0 { return .up(-best) }
        return .none
    }

    private func score(_ a: [UInt64], _ aStart: Int, _ b: [UInt64], _ bStart: Int, _ count: Int) -> Double {
        guard count > 0 else { return 0 }
        // 同じ色の行（空白）ばかりの一致に引っぱられないよう、違う内容の行が少ない比較は弱くする。
        var same = 0
        var distinct = Set<UInt64>()
        for i in 0..<count {
            if a[aStart + i] == b[bStart + i] {
                same += 1
                if distinct.count < 8 { distinct.insert(a[aStart + i]) }
            }
        }
        let ratio = Double(same) / Double(count)
        return distinct.count < 3 ? ratio * 0.5 : ratio
    }
}

/// つないだ結果を「どの撮影の、どの行範囲を、どの順に並べるか」として持つ。
/// 画像そのものは呼び出し側が組み立てる。
public struct StitchPlan: Sendable {
    public struct Segment: Equatable, Sendable {
        public var frame: Int
        public var rowStart: Int
        public var rowCount: Int

        public init(frame: Int, rowStart: Int, rowCount: Int) {
            self.frame = frame
            self.rowStart = rowStart
            self.rowCount = rowCount
        }
    }

    public let frameHeight: Int
    private var body: [Segment] = []
    /// 上に固定された部分（上へスクロールしたときだけ切り出す）。
    private var header: Segment?
    /// 下に固定された部分（下へスクロールしたときだけ切り出す）。
    private var footer: Segment?

    public init(frameHeight: Int) {
        self.frameHeight = frameHeight
    }

    /// 並べる順の区切り。
    public var segments: [Segment] {
        var out: [Segment] = []
        if let header { out.append(header) }
        out += body
        if let footer { out.append(footer) }
        return out
    }

    public var height: Int {
        segments.reduce(0) { $0 + $1.rowCount }
    }

    /// 最初の撮影。
    public mutating func start() {
        body = [Segment(frame: 0, rowStart: 0, rowCount: frameHeight)]
        header = nil
        footer = nil
    }

    /// frame 番目の撮影を、前の撮影からの動きに応じて足す。足したら true。
    @discardableResult
    public mutating func add(frame: Int, direction: ScrollStitcher.Direction, margins: (top: Int, bottom: Int), maxHeight: Int) -> Bool {
        switch direction {
        case .none:
            return false
        case .down(let s):
            guard height + s <= maxHeight else { return false }
            let b = margins.bottom
            let current = footer?.rowCount ?? 0
            if b > current { trimEnd(b - current) }
            footer = b > 0 ? Segment(frame: frame, rowStart: frameHeight - b, rowCount: b) : (current > 0 ? footer : nil)
            body.append(Segment(frame: frame, rowStart: frameHeight - max(b, current) - s, rowCount: s))
            return true
        case .up(let s):
            guard height + s <= maxHeight else { return false }
            let t = margins.top
            let current = header?.rowCount ?? 0
            if t > current { trimStart(t - current) }
            header = t > 0 ? Segment(frame: frame, rowStart: 0, rowCount: t) : (current > 0 ? header : nil)
            body.insert(Segment(frame: frame, rowStart: max(t, current), rowCount: s), at: 0)
            return true
        }
    }

    private mutating func trimEnd(_ n: Int) {
        var left = n
        while left > 0, var last = body.popLast() {
            if last.rowCount > left {
                last.rowCount -= left
                body.append(last)
                left = 0
            } else {
                left -= last.rowCount
            }
        }
    }

    private mutating func trimStart(_ n: Int) {
        var left = n
        while left > 0, !body.isEmpty {
            var first = body.removeFirst()
            if first.rowCount > left {
                first.rowStart += left
                first.rowCount -= left
                body.insert(first, at: 0)
                left = 0
            } else {
                left -= first.rowCount
            }
        }
    }
}
