import XCTest
import CoreGraphics
@testable import ShotCore

final class ColorMathTests: XCTestCase {
    func testHexRoundTrip() {
        let c = RGBAColor(r8: 0x12, g8: 0xAB, b8: 0xEF)
        XCTAssertEqual(ColorMath.hex(c), "#12ABEF")
        XCTAssertEqual(ColorMath.parseHex("#12abef"), c)
        XCTAssertEqual(ColorMath.parseHex("fff"), .white)
        XCTAssertNil(ColorMath.parseHex("#12"))
    }

    func testFormats() {
        let orange = RGBAColor(r8: 255, g8: 128, b8: 0)
        XCTAssertEqual(ColorMath.string(orange, format: .rgb), "rgb(255, 128, 0)")
        XCTAssertEqual(ColorMath.string(orange, format: .hsl), "hsl(30, 100%, 50%)")
    }

    func testOKLCHOfRed() {
        let (l, c, h) = ColorMath.oklch(RGBAColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(l, 0.628, accuracy: 0.002)
        XCTAssertEqual(c, 0.2577, accuracy: 0.002)
        XCTAssertEqual(h, 29.23, accuracy: 0.2)
    }

    func testOKLCHOfGrayHasNoHue() {
        let (_, c, h) = ColorMath.oklch(RGBAColor(r8: 128, g8: 128, b8: 128))
        XCTAssertLessThan(c, 0.001)
        XCTAssertEqual(h, 0)
    }

    func testWCAG() {
        XCTAssertEqual(ColorMath.contrastRatio(.black, .white), 21, accuracy: 0.01)
        XCTAssertEqual(ColorMath.contrastRatio(.white, .white), 1, accuracy: 0.0001)
        let gray = RGBAColor(r8: 0x76, g8: 0x76, b8: 0x76)
        let result = ColorMath.wcag(text: gray, background: .white)
        XCTAssertTrue(result.aaNormal)       // 4.54
        XCTAssertFalse(result.aaaNormal)
    }

    func testAPCA() {
        XCTAssertEqual(ColorMath.apcaContrast(text: .black, background: .white), 106.04, accuracy: 0.1)
        XCTAssertEqual(ColorMath.apcaContrast(text: .white, background: .black), -107.88, accuracy: 0.1)
        XCTAssertEqual(ColorMath.apcaContrast(text: .white, background: .white), 0)
    }

    func testContrastingTextColor() {
        XCTAssertEqual(RGBAColor.yellow.contrastingTextColor, .black)
        XCTAssertEqual(RGBAColor.blue.contrastingTextColor, .white)
    }
}

final class ShortcutDefaultsTests: XCTestCase {
    /// Shottr と同じ既定（全画面 ⇧⌘1、範囲 ⇧⌘2、ほかはなし）。
    func testDefaultsMatchShottr() {
        let s = ShotSettings()
        XCTAssertEqual(s.fullscreenShortcut?.displayString, "⇧⌘1")
        XCTAssertEqual(s.areaShortcut?.displayString, "⇧⌘2")
        XCTAssertEqual(s.fullscreenShortcut?.keyCode, 18)
        XCTAssertEqual(s.areaShortcut?.keyCode, 19)
        XCTAssertNil(s.windowShortcut)
        XCTAssertNil(s.scrollingShortcut)
        XCTAssertNil(s.textRecognitionShortcut)
        XCTAssertNil(s.delayedShortcut)
        XCTAssertNil(s.repeatAreaShortcut)
        XCTAssertNil(s.colorPickerShortcut)
    }
}

final class FilenameTemplateTests: XCTestCase {
    func testTemplate() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 1; comps.day = 5
        comps.hour = 7; comps.minute = 8; comps.second = 9
        let tz = TimeZone(identifier: "Asia/Tokyo")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let date = cal.date(from: comps)!
        let name = FilenameTemplate.make(template: FilenameTemplate.defaultTemplate, date: date, timeZone: tz)
        XCTAssertEqual(name, "Shot 2026-01-05 07.08.09")
        XCTAssertEqual(FilenameTemplate.make(template: "{yy}{MM}/{n}", date: date, number: 3, timeZone: tz), "2601-3")
    }

    func testSanitize() {
        XCTAssertEqual(FilenameTemplate.sanitize("  "), "Shot")
        XCTAssertEqual(FilenameTemplate.sanitize("..secret"), "secret")
        XCTAssertEqual(FilenameTemplate.sanitize("a:b"), "a.b")
    }

    func testUniqueURL() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/a.png", "/tmp/x/a 2.png"]
        let url = FilenameTemplate.uniqueURL(directory: dir, baseName: "a", fileExtension: "png") { taken.contains($0.path) }
        XCTAssertEqual(url.lastPathComponent, "a 3.png")
    }
}

final class SettingsTests: XCTestCase {
    func testClearedShortcutStaysCleared() throws {
        var s = ShotSettings()
        s.areaShortcut = nil
        s.lineWidth = 7
        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(ShotSettings.self, from: data)
        XCTAssertNil(decoded.areaShortcut)
        XCTAssertEqual(decoded.lineWidth, 7)
        XCTAssertEqual(decoded, s)
    }

    func testMissingKeysUseDefaults() throws {
        let decoded = try JSONDecoder().decode(ShotSettings.self, from: Data("{\"lineWidth\": 2}".utf8))
        XCTAssertEqual(decoded.lineWidth, 2)
        XCTAssertEqual(decoded.areaShortcut, .defaultArea)
        XCTAssertNil(decoded.textRecognitionShortcut)
        XCTAssertEqual(decoded.afterCapture, .editor)
    }

    func testScrollHeightClamp() {
        var s = ShotSettings()
        s.scrollMaxHeight = 10
        XCTAssertEqual(s.clampedScrollMaxHeight, 1_000)
        s.scrollMaxHeight = 999_999
        XCTAssertEqual(s.clampedScrollMaxHeight, 200_000)
    }
}

final class GeometryTests: XCTestCase {
    func testSquare() {
        let r = Geometry.squareRect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 0, y: 40))
        XCTAssertEqual(r, CGRect(x: -20, y: 10, width: 30, height: 30))
    }

    func testControlPointPassesThroughDraggedPoint() {
        let a = CGPoint(x: 0, y: 0), b = CGPoint(x: 100, y: 0), m = CGPoint(x: 50, y: 40)
        let c = Geometry.controlPoint(passingThrough: m, from: a, to: b)
        let mid = Geometry.quadPoint(a, c, b, t: 0.5)
        XCTAssertEqual(mid.x, m.x, accuracy: 0.001)
        XCTAssertEqual(mid.y, m.y, accuracy: 0.001)
    }

    func testSimplify() {
        let pts = (0...100).map { CGPoint(x: CGFloat($0), y: 0) }
        XCTAssertEqual(Geometry.simplify(pts, tolerance: 0.5).count, 2)
    }
}

final class EditorStateTests: XCTestCase {
    func testRotateClockwise() {
        var state = EditorState(imageSize: CGSize(width: 100, height: 50))
        state.annotations = [Annotation(kind: .rectangle, start: CGPoint(x: 10, y: 5), end: CGPoint(x: 20, y: 15))]
        state.rotateClockwise(imageSize: CGSize(width: 100, height: 50))
        XCTAssertEqual(state.canvasRect, CGRect(x: 0, y: 0, width: 50, height: 100))
        // (10,5) → (45,10)、(20,15) → (35,20)
        XCTAssertEqual(state.annotations[0].rect, CGRect(x: 35, y: 10, width: 10, height: 10))
    }

    func testScale() {
        var state = EditorState(imageSize: CGSize(width: 100, height: 50))
        state.annotations = [Annotation(kind: .arrow, start: .zero, end: CGPoint(x: 10, y: 10), lineWidth: 4)]
        state.scale(by: 0.5)
        XCTAssertEqual(state.canvasRect.size, CGSize(width: 50, height: 25))
        XCTAssertEqual(state.annotations[0].end, CGPoint(x: 5, y: 5))
        XCTAssertEqual(state.annotations[0].lineWidth, 2, accuracy: 0.0001)
    }

    func testRenumberSteps() {
        var state = EditorState(imageSize: CGSize(width: 10, height: 10))
        state.annotations = [
            Annotation(kind: .step, start: .zero, end: .zero, number: 5),
            Annotation(kind: .arrow, start: .zero, end: .zero),
            Annotation(kind: .step, start: .zero, end: .zero, number: 9),
        ]
        state.renumberSteps()
        XCTAssertEqual(state.annotations.filter { $0.kind == .step }.map(\.number), [1, 2])
        XCTAssertEqual(state.nextStepNumber, 3)
    }

    func testDrawingOrderPutsEffectsFirst() {
        var state = EditorState(imageSize: CGSize(width: 10, height: 10))
        state.annotations = [
            Annotation(kind: .arrow, start: .zero, end: .zero),
            Annotation(kind: .blur, start: .zero, end: .zero),
            Annotation(kind: .spotlight, start: .zero, end: .zero),
        ]
        XCTAssertEqual(state.drawingOrder.map(\.kind), [.blur, .arrow])
        XCTAssertEqual(state.spotlights.count, 1)
    }

    func testCodableRoundTrip() throws {
        var state = EditorState(imageSize: CGSize(width: 10, height: 10), pixelsPerPoint: 2)
        state.annotations = [Annotation(kind: .text, start: CGPoint(x: 1, y: 2), end: .zero, text: "こんにちは")]
        state.backdrop.enabled = true
        let data = try JSONEncoder().encode(state)
        XCTAssertEqual(try JSONDecoder().decode(EditorState.self, from: data), state)
    }

    func testOutputSizeIncludesBackdrop() {
        var state = EditorState(imageSize: CGSize(width: 100, height: 50))
        state.backdrop.enabled = true
        state.backdrop.padding = 10
        XCTAssertEqual(state.outputSize, CGSize(width: 120, height: 70))
    }
}

final class EdgeFinderTests: XCTestCase {
    /// 白地の中に 10〜19 の黒い四角。
    private func box() -> PixelBuffer {
        PixelBuffer(width: 40, height: 30) { x, y in
            (10...19).contains(x) && (10...19).contains(y) ? (0, 0, 0) : (255, 255, 255)
        }
    }

    func testExtents() {
        let e = EdgeFinder.extents(in: box(), x: 12, y: 15)!
        XCTAssertEqual(e.left, 2)
        XCTAssertEqual(e.right, 7)
        XCTAssertEqual(e.width, 10)
        XCTAssertEqual(e.height, 10)
    }

    func testTrim() {
        let r = EdgeFinder.trim(in: box(), x: 2, y: 2, width: 30, height: 25)!
        XCTAssertEqual(r.0, 10)
        XCTAssertEqual(r.1, 10)
        XCTAssertEqual(r.2, 10)
        XCTAssertEqual(r.3, 10)
    }

    func testTrimEmpty() {
        let plain = PixelBuffer(width: 10, height: 10) { _, _ in (1, 2, 3) }
        XCTAssertNil(EdgeFinder.trim(in: plain, x: 0, y: 0, width: 10, height: 10))
    }

    func testAverageAndBorderColor() {
        let b = box()
        XCTAssertEqual(b.averageColor(x: 10, y: 10, width: 10, height: 10), .black)
        XCTAssertEqual(b.borderMedianColor(x: 12, y: 12, width: 3, height: 3), .black)
        XCTAssertEqual(b.borderMedianColor(x: 9, y: 9, width: 12, height: 12), .white)
    }
}

final class ScrollStitcherTests: XCTestCase {
    /// 縦に長いページ（行ごとに違う模様）。
    private func page(height: Int) -> PixelBuffer {
        PixelBuffer(width: 20, height: height) { x, y in
            (UInt8((y * 7) % 251), UInt8((y * 13 + x) % 241), UInt8((y / 3) % 255))
        }
    }

    /// ページの top 行目から h 行を切り出し、上に header 行・下に footer 行の固定部分を付ける。
    private func window(_ p: PixelBuffer, top: Int, height h: Int, header: Int = 0, footer: Int = 0) -> PixelBuffer {
        PixelBuffer(width: p.width, height: h) { x, y in
            if y < header { return (200, 10, UInt8(y)) }
            if y >= h - footer { return (10, 200, UInt8(y - (h - footer))) }
            let c = p.color(x, top + y)!
            return (UInt8(c.r8), UInt8(c.g8), UInt8(c.b8))
        }
    }

    func testDetectsDownAndUp() {
        let p = page(height: 600)
        let a = ScrollStitcher.rowHashes(window(p, top: 0, height: 200))
        let b = ScrollStitcher.rowHashes(window(p, top: 37, height: 200))
        let stitcher = ScrollStitcher()
        if case .down(let s) = stitcher.offset(previous: a, current: b) {
            XCTAssertEqual(s, 37)
        } else {
            XCTFail("下へのスクロールを見つけられない")
        }
        if case .up(let s) = stitcher.offset(previous: b, current: a) {
            XCTAssertEqual(s, 37)
        } else {
            XCTFail("上へのスクロールを見つけられない")
        }
    }

    func testNoMovement() {
        let p = page(height: 300)
        let a = ScrollStitcher.rowHashes(window(p, top: 10, height: 200))
        if case .none = ScrollStitcher().offset(previous: a, current: a) {} else {
            XCTFail("動いていないのに動いたと判断した")
        }
    }

    func testPlanWithFixedHeaderAndFooter() {
        let p = page(height: 800)
        let h = 200, header = 20, footer = 15
        let frames = [0, 50, 120].map { window(p, top: $0, height: h, header: header, footer: footer) }
        let hashes = frames.map(ScrollStitcher.rowHashes)
        var plan = StitchPlan(frameHeight: h)
        plan.start()
        let stitcher = ScrollStitcher()
        for i in 1..<frames.count {
            let dir = stitcher.offset(previous: hashes[i - 1], current: hashes[i])
            let margins = ScrollStitcher.fixedMargins(hashes[i - 1], hashes[i])
            XCTAssertTrue(plan.add(frame: i, direction: dir, margins: margins, maxHeight: 10_000))
        }
        // ヘッダー + ページの 120+165 行 + フッター
        XCTAssertEqual(plan.height, 200 + 120)

        // 組み立てた結果が、ページをそのまま縦に並べたものと同じか。
        var rows: [UInt64] = []
        for seg in plan.segments {
            rows += hashes[seg.frame][seg.rowStart..<(seg.rowStart + seg.rowCount)]
        }
        let tall = ScrollStitcher.rowHashes(window(p, top: 0, height: 120 + h, header: header, footer: footer))
        XCTAssertEqual(rows, tall)
    }

    func testMaxHeight() {
        var plan = StitchPlan(frameHeight: 100)
        plan.start()
        XCTAssertFalse(plan.add(frame: 1, direction: .down(50), margins: (0, 0), maxHeight: 120))
        XCTAssertTrue(plan.add(frame: 1, direction: .down(20), margins: (0, 0), maxHeight: 120))
        XCTAssertEqual(plan.height, 120)
    }
}

final class WobbleTests: XCTestCase {
    func testDeterministic() {
        let id = UUID()
        var a = WobbleGenerator(seed: id)
        var b = WobbleGenerator(seed: id)
        let pa = a.wobblyLine(from: .zero, to: CGPoint(x: 100, y: 0), amount: 4)
        let pb = b.wobblyLine(from: .zero, to: CGPoint(x: 100, y: 0), amount: 4)
        XCTAssertEqual(pa, pb)
        XCTAssertTrue(pa.allSatisfy { abs($0.y) <= 4 })
    }
}
