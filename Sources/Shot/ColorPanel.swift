import AppKit
import SwiftUI
import ShotCore

/// 拾った色の書き方の一覧と、2色のコントラスト（WCAG 2.x と APCA）。
final class ColorPanelController: ObservableObject {
    @Published var first: RGBAColor = .black
    @Published var second: RGBAColor = .white
    private var panel: NSPanel?
    private let settings: () -> ShotSettings

    init(settings: @escaping () -> ShotSettings) {
        self.settings = settings
    }

    func set(_ color: RGBAColor, second isSecond: Bool) {
        if isSecond {
            second = color
        } else {
            first = color
        }
    }

    func show() {
        if panel == nil {
            let p = NSPanel(
                contentRect: CGRect(x: 0, y: 0, width: 340, height: 420),
                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.title = "色とコントラスト"
            p.isFloatingPanel = true
            p.level = .floating
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: ColorPanelView(model: self, format: settings().colorFormat))
            p.center()
            panel = p
        }
        panel?.orderFrontRegardless()
    }

    func swap() {
        (first, second) = (second, first)
    }
}

private struct ColorPanelView: View {
    @ObservedObject var model: ColorPanelController
    let format: ColorFormat
    @State private var firstHex = ""
    @State private var secondHex = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                swatch(model.first, title: "文字の色", hex: $firstHex) { model.first = $0 }
                Button { model.swap() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help("入れ替える")
                swatch(model.second, title: "背景の色", hex: $secondHex) { model.second = $0 }
            }
            preview
            contrast
            Divider()
            Text("書き方（クリックでコピー）").font(.caption).foregroundStyle(.secondary)
            ForEach(ColorFormat.allCases, id: \.self) { f in
                let text = ColorMath.string(model.first, format: f)
                Button {
                    Exporter.copyText(text)
                    HUD.show("コピーしました: \(text)")
                } label: {
                    HStack {
                        Text(f.label).frame(width: 54, alignment: .leading).foregroundStyle(.secondary)
                        Text(text).font(.system(.body, design: .monospaced))
                        Spacer()
                        Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("編集画面の「色を拾う」でクリックすると文字の色、⇧クリックすると背景の色になります。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 340)
        .onAppear { syncHex() }
        .onChange(of: model.first) { syncHex() }
        .onChange(of: model.second) { syncHex() }
    }

    private func syncHex() {
        firstHex = ColorMath.hex(model.first)
        secondHex = ColorMath.hex(model.second)
    }

    private func swatch(_ c: RGBAColor, title: String, hex: Binding<String>, set: @escaping (RGBAColor) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 6)
                .fill(c.swiftUIColor)
                .frame(width: 120, height: 40)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
            TextField("#RRGGBB", text: hex)
                .font(.system(.body, design: .monospaced))
                .frame(width: 120)
                .onSubmit {
                    if let parsed = ColorMath.parseHex(hex.wrappedValue) { set(parsed) }
                }
        }
    }

    private var preview: some View {
        Text("あいう Aa 123")
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(model.first.swiftUIColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(model.second.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
    }

    private var contrast: some View {
        let w = ColorMath.wcag(text: model.first, background: model.second)
        let apca = ColorMath.apcaContrast(text: model.first, background: model.second)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("WCAG 2").font(.headline)
                Text(String(format: "%.2f : 1", w.ratio)).font(.system(.body, design: .monospaced))
            }
            HStack(spacing: 10) {
                badge("AA", w.aaNormal)
                badge("AA 大きい文字", w.aaLarge)
                badge("AAA", w.aaaNormal)
                badge("AAA 大きい文字", w.aaaLarge)
            }
            HStack {
                Text("APCA").font(.headline)
                Text(String(format: "Lc %.1f", apca)).font(.system(.body, design: .monospaced))
                Text(apcaNote(abs(apca))).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func badge(_ title: String, _ ok: Bool) -> some View {
        Label(title, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle")
            .font(.caption)
            .foregroundStyle(ok ? Color.green : Color.secondary)
    }

    /// APCA の目安（読みやすさの段階）。
    private func apcaNote(_ lc: Double) -> String {
        switch lc {
        case 90...: return "本文に十分"
        case 75..<90: return "本文の目安"
        case 60..<75: return "大きめの文字向け"
        case 45..<60: return "見出し向け"
        case 30..<45: return "大きな飾り文字のみ"
        default: return "文字には不足"
        }
    }
}
