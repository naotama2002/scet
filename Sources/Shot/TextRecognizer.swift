import AppKit
import Vision

/// 文字と QR コードの読み取り（Vision。すべてこの Mac の中で処理する）。
enum TextRecognizer {
    struct Result {
        var text: String
        var codes: [String]

        var isEmpty: Bool { text.isEmpty && codes.isEmpty }

        /// クリップボードに入れる文字（QR があればその中身を先に）。
        var clipboardText: String {
            (codes + (text.isEmpty ? [] : [text])).joined(separator: "\n")
        }
    }

    static let languages = ["ja-JP", "en-US", "zh-Hans", "zh-Hant", "ko-KR"]

    static func recognize(_ image: CGImage, removeLineBreaks: Bool, completion: @escaping (Result) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            textRequest.recognitionLanguages = languages
            let barcodeRequest = VNDetectBarcodesRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try? handler.perform([textRequest, barcodeRequest])

            let lines = (textRequest.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let codes = (barcodeRequest.results ?? []).compactMap { $0.payloadStringValue }
            var seen = Set<String>()
            let uniqueCodes = codes.filter { seen.insert($0).inserted }
            let text = removeLineBreaks ? joinLines(lines) : lines.joined(separator: "\n")
            DispatchQueue.main.async {
                completion(Result(text: text, codes: uniqueCodes))
            }
        }
    }

    /// 改行を取り除いてつなぐ。英数字どうしの間だけ空白を入れる（日本語はそのままつなぐ）。
    static func joinLines(_ lines: [String]) -> String {
        var out = ""
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if let last = out.last, let first = trimmed.first, isWordChar(last), isWordChar(first) {
                if last == "-" {
                    out.removeLast()
                } else {
                    out += " "
                }
            }
            out += trimmed
        }
        return out
    }

    private static func isWordChar(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber || c == "," || c == "." || c == "-")
    }

    /// 文字がある場所（画像の画素、左上原点）。「文字だけ消す」に使う。
    static func textBoxes(_ image: CGImage) -> [CGRect] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = languages
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).map { obs in
            let b = obs.boundingBox
            return CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
                .insetBy(dx: -2, dy: -2)
        }
    }
}
