import AppKit
import Combine
import ShotCore

/// 編集画面の道具。
enum Tool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, oval, text, pen, highlighter, spotlight, step, magnifier, blur, pixelate, erase, ruler, color

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: return "選択・切り抜き"
        case .arrow: return "矢印"
        case .line: return "線"
        case .rectangle: return "四角"
        case .oval: return "楕円"
        case .text: return "文字"
        case .pen: return "手書き"
        case .highlighter: return "蛍光ペン"
        case .spotlight: return "スポットライト"
        case .step: return "番号"
        case .magnifier: return "拡大鏡"
        case .blur: return "ぼかし"
        case .pixelate: return "モザイク"
        case .erase: return "消しゴム（周りの色で塗る）"
        case .ruler: return "定規"
        case .color: return "色を拾う"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "crop"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .oval: return "circle"
        case .text: return "textformat"
        case .pen: return "scribble"
        case .highlighter: return "highlighter"
        case .spotlight: return "flashlight.on.fill"
        case .step: return "1.circle"
        case .magnifier: return "plus.magnifyingglass"
        case .blur: return "drop"
        case .pixelate: return "square.grid.3x3"
        case .erase: return "eraser"
        case .ruler: return "ruler"
        case .color: return "eyedropper"
        }
    }

    /// 1文字のショートカット。
    var key: Character {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .line: return "l"
        case .rectangle: return "r"
        case .oval: return "o"
        case .text: return "t"
        case .pen: return "p"
        case .highlighter: return "h"
        case .spotlight: return "s"
        case .step: return "n"
        case .magnifier: return "m"
        case .blur: return "b"
        case .pixelate: return "x"
        case .erase: return "e"
        case .ruler: return "u"
        case .color: return "i"
        }
    }

    var annotationKind: AnnotationKind? {
        switch self {
        case .arrow: return .arrow
        case .line: return .line
        case .rectangle: return .rectangle
        case .oval: return .oval
        case .text: return .text
        case .pen: return .pen
        case .highlighter: return .highlighter
        case .spotlight: return .spotlight
        case .step: return .step
        case .magnifier: return .magnifier
        case .blur: return .blur
        case .pixelate: return .pixelate
        case .erase: return .erase
        case .select, .ruler, .color: return nil
        }
    }

    var hint: String {
        switch self {
        case .select: return "ドラッグで範囲 → Enter: 切り抜き　⌫: 消す　⌥⌫: 文字だけ消す　⌘O: 文字を読む　⌘2: 範囲を拡大　Q/W: 角を拡大"
        case .arrow: return "ドラッグで矢印。選択して中央の点を動かすと曲がります　⇧: 45度ごと"
        case .line: return "ドラッグで線　⇧: 45度ごと"
        case .rectangle, .oval: return "ドラッグで描く　⇧: 正方形・正円"
        case .text: return "クリックして入力　⌥↩: 改行　↩: 確定"
        case .pen: return "ドラッグでなぞる"
        case .highlighter: return "ドラッグで塗る"
        case .spotlight: return "ドラッグで、目立たせたい場所以外を暗くします　選んで 1〜9: 暗さ"
        case .step: return "クリックで 1, 2, 3 … と番号を置きます　選んで数字: 番号を変える"
        case .magnifier: return "拡大したい場所からドラッグ（距離が大きさ）"
        case .blur, .pixelate: return "隠したい場所をドラッグ"
        case .erase: return "消したい場所をドラッグ（周りの色で塗りつぶします）"
        case .ruler: return "色の変わり目までの距離を表示　ドラッグで大きさを測る　クリックでガイド線"
        case .color: return "クリックで色をコピー（どの道具でも Tab でカーソルの下の色）　⇧クリックで比べる色　ドラッグで平均の色"
        }
    }

    static let drawingTools: [Tool] = [.select, .arrow, .line, .rectangle, .oval, .text, .pen, .highlighter, .spotlight, .step, .magnifier, .blur, .pixelate, .erase, .ruler, .color]
}

/// 合成するときの置き方。
enum ImagePlacement {
    case overlay
    case right
    case below
}

/// 編集中の1枚。画像と注釈、元に戻す履歴を持つ。
final class EditorDocument: ObservableObject {
    let id: UUID
    @Published private(set) var image: CGImage
    @Published var state: EditorState {
        didSet { changed() }
    }
    @Published var tool: Tool = .arrow {
        didSet {
            if tool != .select { region = nil }
            changed()
        }
    }
    @Published var selectedID: UUID? {
        didSet {
            loadStyleFromSelection()
            changed()
        }
    }
    /// 選択ツールで囲んだ範囲（切り抜き・消す・文字の読み取り用）。
    @Published var region: CGRect? {
        didSet { changed() }
    }
    /// ガイド線（書き出さない）。
    @Published var guides: [CGPoint] = [] {
        didSet { changed() }
    }

    // 次に描く注釈の見た目（ポイント単位。描くときに画素へ直す）。
    @Published var color: RGBAColor
    @Published var lineWidth: Double
    @Published var fontSize: Double
    @Published var filled = false
    @Published var handDrawn: Bool

    /// 保存・コピーしたことを、ボタンに少しの間だけ出す。
    enum Flash: Equatable {
        case saved
        case copied
    }

    @Published private(set) var flashing: Flash?
    private var flashWork: DispatchWorkItem?

    func flash(_ kind: Flash) {
        flashWork?.cancel()
        flashing = kind
        let work = DispatchWorkItem { [weak self] in self?.flashing = nil }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var statusText = ""

    let effects = EffectCache()
    let images = AnnotationImageCache()
    /// 描き直しの合図（キャンバスが受け取る）。
    var onChange: (() -> Void)?

    private var undoStack: [(CGImage, EditorState)] = []
    private var redoStack: [(CGImage, EditorState)] = []
    private var cachedBuffer: (CGImage, PixelBuffer)?
    private var applyingStyle = false

    init(id: UUID = UUID(), image: CGImage, state: EditorState? = nil, pixelsPerPoint: CGFloat, settings: ShotSettings) {
        self.id = id
        self.image = image
        self.state = state ?? EditorState(imageSize: CGSize(width: image.width, height: image.height), pixelsPerPoint: Double(pixelsPerPoint))
        color = settings.annotationColor
        lineWidth = settings.lineWidth
        fontSize = settings.fontSize
        handDrawn = settings.handDrawn
    }

    var pixelsPerPoint: CGFloat { CGFloat(max(state.pixelsPerPoint, 1)) }

    private func changed() {
        onChange?()
    }

    // MARK: - 元に戻す

    /// 変更の前に呼ぶ。
    func checkpoint() {
        undoStack.append((image, state))
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    func commit(_ body: (inout EditorState) -> Void) {
        checkpoint()
        var s = state
        body(&s)
        state = s
    }

    /// 変更がなかったときに、直前の checkpoint を取り消す。
    func dropLastCheckpoint() {
        _ = undoStack.popLast()
        updateUndoFlags()
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append((image, state))
        image = last.0
        state = last.1
        selectedID = nil
        region = nil
        updateUndoFlags()
        changed()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append((image, state))
        image = next.0
        state = next.1
        selectedID = nil
        updateUndoFlags()
        changed()
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: - 描画

    var renderContext: Renderer.Context {
        Renderer.Context(image: image, state: state, effects: effects, images: images)
    }

    func render() -> CGImage? {
        Renderer.render(renderContext)
    }

    /// 書き出す画像の1ポイントあたりの画素数。
    var outputPixelsPerPoint: CGFloat { pixelsPerPoint }

    var pixelBuffer: PixelBuffer? {
        if let cachedBuffer, cachedBuffer.0 === image { return cachedBuffer.1 }
        guard let buffer = ImageUtils.pixelBuffer(from: image) else { return nil }
        cachedBuffer = (image, buffer)
        return buffer
    }

    // MARK: - 注釈

    var selected: Annotation? {
        guard let selectedID else { return nil }
        return state.annotations.first { $0.id == selectedID }
    }

    func index(of id: UUID) -> Int? {
        state.annotations.firstIndex { $0.id == id }
    }

    /// 今の見た目で新しい注釈を作る（まだ追加しない）。
    func makeAnnotation(kind: AnnotationKind, at p: CGPoint) -> Annotation {
        let ppp = Double(pixelsPerPoint)
        var a = Annotation(
            kind: kind,
            start: p,
            end: p,
            color: color,
            lineWidth: lineWidth * ppp,
            fontSize: fontSize * ppp,
            filled: filled,
            handDrawn: handDrawn
        )
        switch kind {
        case .erase:
            a.color = .white
        case .step:
            a.number = state.nextStepNumber
        case .spotlight:
            a.filled = filled
            a.magnification = 5   // 暗さ（1〜9）
        default:
            break
        }
        return a
    }

    func add(_ a: Annotation, select: Bool = true) {
        commit { $0.annotations.append(a) }
        if select { selectedID = a.id }
    }

    func update(_ a: Annotation, recordUndo: Bool = true) {
        guard let i = index(of: a.id) else { return }
        if recordUndo { checkpoint() }
        var s = state
        s.annotations[i] = a
        state = s
    }

    func deleteSelected() {
        guard let id = selectedID, let i = index(of: id) else { return }
        commit {
            $0.annotations.remove(at: i)
            $0.renumberSteps()
        }
        selectedID = nil
    }

    func bringSelectedToFront() {
        guard let id = selectedID, let i = index(of: id) else { return }
        commit {
            let a = $0.annotations.remove(at: i)
            $0.annotations.append(a)
            $0.renumberSteps()
        }
    }

    /// 選んだ注釈の見た目を、道具の欄に映す。
    private func loadStyleFromSelection() {
        guard let a = selected else { return }
        applyingStyle = true
        let ppp = Double(pixelsPerPoint)
        if a.kind != .erase && a.kind != .image { color = a.color }
        lineWidth = a.lineWidth / ppp
        fontSize = a.fontSize / ppp
        filled = a.filled
        handDrawn = a.handDrawn
        applyingStyle = false
    }

    /// 道具の欄で見た目を変えたら、選んでいる注釈にも当てる。
    func applyStyleToSelection() {
        guard !applyingStyle, var a = selected else { return }
        let ppp = Double(pixelsPerPoint)
        let newWidth = lineWidth * ppp, newFont = fontSize * ppp
        guard a.color != color || abs(a.lineWidth - newWidth) > 0.01 || abs(a.fontSize - newFont) > 0.01 || a.filled != filled || a.handDrawn != handDrawn else { return }
        if a.kind != .erase && a.kind != .image && a.kind != .blur && a.kind != .pixelate { a.color = color }
        a.lineWidth = newWidth
        a.fontSize = newFont
        a.filled = filled
        a.handDrawn = handDrawn
        if a.kind == .text {
            let size = Renderer.textSize(a)
            a.end = CGPoint(x: a.start.x + size.width, y: a.start.y + size.height)
        }
        update(a)
    }

    // MARK: - 画像の操作

    /// 切り抜き（書き出す範囲を変えるだけ。元の画像と注釈は残る）。
    func crop(to rect: CGRect) {
        let r = Geometry.integral(rect)
        guard r.width >= 2, r.height >= 2 else { return }
        commit { $0.canvasRect = r }
        region = nil
    }

    /// 範囲を周りの色で塗りつぶす。textOnly なら文字のところだけ。
    func erase(region rect: CGRect, textOnly: Bool) {
        let r = Geometry.clamp(Geometry.integral(rect), to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard r.width >= 1, r.height >= 1, let buffer = pixelBuffer else { return }
        var boxes: [CGRect] = [r]
        if textOnly {
            guard let piece = ImageUtils.crop(image, to: r) else { return }
            boxes = TextRecognizer.textBoxes(piece).map { $0.offsetBy(dx: r.minX, dy: r.minY).intersection(r) }.filter { !$0.isNull }
            if boxes.isEmpty {
                HUD.show("文字が見つかりませんでした")
                return
            }
        }
        var added: [Annotation] = []
        for box in boxes {
            let b = Geometry.integral(box)
            let fill = buffer.borderMedianColor(x: Int(b.minX), y: Int(b.minY), width: Int(b.width), height: Int(b.height)) ?? .white
            var a = Annotation(kind: .erase, start: b.origin, end: CGPoint(x: b.maxX, y: b.maxY))
            a.color = fill
            added.append(a)
        }
        commit { $0.annotations.append(contentsOf: added) }
        region = nil
    }

    func rotateClockwise() {
        guard let rotated = ImageUtils.rotateClockwise(image) else { return }
        checkpoint()
        let oldSize = CGSize(width: image.width, height: image.height)
        var s = state
        // 重ねた画像の向きは変えず、位置だけ移す。
        s.rotateClockwise(imageSize: oldSize)
        image = rotated
        state = s
        region = nil
        guides = []
    }

    func resize(factor: CGFloat) {
        guard factor > 0, abs(factor - 1) > 0.001, let resized = ImageUtils.resize(image, factor: factor) else { return }
        checkpoint()
        var s = state
        s.scale(by: Double(factor))
        image = resized
        state = s
        region = nil
        guides = []
    }

    /// 画像を重ねる・並べる。
    func addImage(_ added: CGImage, pixelsPerPoint addedScale: CGFloat, placement: ImagePlacement) {
        guard let data = ImageUtils.encode(added, format: .png, pixelsPerPoint: addedScale) else { return }
        let factor = pixelsPerPoint / max(addedScale, 1)
        var size = CGSize(width: CGFloat(added.width) * factor, height: CGFloat(added.height) * factor)
        let canvas = state.canvasRect
        let gap = 16 * pixelsPerPoint
        var origin: CGPoint
        var newCanvas = canvas
        switch placement {
        case .overlay:
            let fit = min(1, canvas.width * 0.8 / max(size.width, 1), canvas.height * 0.8 / max(size.height, 1))
            size = CGSize(width: size.width * fit, height: size.height * fit)
            origin = CGPoint(x: canvas.midX - size.width / 2, y: canvas.midY - size.height / 2)
        case .right:
            origin = CGPoint(x: canvas.maxX + gap, y: canvas.minY)
            newCanvas = canvas.union(CGRect(origin: origin, size: size))
        case .below:
            origin = CGPoint(x: canvas.minX, y: canvas.maxY + gap)
            newCanvas = canvas.union(CGRect(origin: origin, size: size))
        }
        let a = Annotation(kind: .image, start: origin, end: CGPoint(x: origin.x + size.width, y: origin.y + size.height), imageData: data)
        commit {
            $0.annotations.append(a)
            $0.canvasRect = Geometry.integral(newCanvas)
            if placement != .overlay && $0.canvasFill == nil { $0.canvasFill = .white }
        }
        selectedID = a.id
        tool = .select
    }

    func setBackdrop(_ body: (inout Backdrop) -> Void) {
        commit { body(&$0.backdrop) }
    }

    func toggleGuide(at p: CGPoint) {
        let tolerance = 4 * pixelsPerPoint
        if let i = guides.firstIndex(where: { abs($0.x - p.x) < tolerance || abs($0.y - p.y) < tolerance }) {
            guides.remove(at: i)
        } else {
            guides.append(CGPoint(x: p.x.rounded(), y: p.y.rounded()))
        }
    }
}
