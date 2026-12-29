import Foundation

/// 保存するファイル名を作る。
///
/// 使える記号: {yyyy} {yy} {MM} {dd} {HH} {mm} {ss} {n}（連番）
public enum FilenameTemplate {
    public static let defaultTemplate = "Shot {yyyy}-{MM}-{dd} {HH}.{mm}.{ss}"

    public static func make(template: String, date: Date, number: Int = 1, calendar: Calendar = Calendar(identifier: .gregorian), timeZone: TimeZone = .current) -> String {
        var cal = calendar
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ v: Int?, _ width: Int) -> String {
            let s = String(v ?? 0)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        let year = c.year ?? 0
        var out = template
        let replacements: [(String, String)] = [
            ("{yyyy}", pad(year, 4)),
            ("{yy}", pad(year % 100, 2)),
            ("{MM}", pad(c.month, 2)),
            ("{dd}", pad(c.day, 2)),
            ("{HH}", pad(c.hour, 2)),
            ("{mm}", pad(c.minute, 2)),
            ("{ss}", pad(c.second, 2)),
            ("{n}", String(number)),
        ]
        for (key, value) in replacements {
            out = out.replacingOccurrences(of: key, with: value)
        }
        return sanitize(out)
    }

    /// ファイル名に使えない文字を取り除く。空になったら "Shot"。
    public static func sanitize(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        if s.isEmpty { s = "Shot" }
        return s
    }

    /// 同じ名前があれば " 2"、" 3" … を付けた URL を返す。
    public static func uniqueURL(directory: URL, baseName: String, fileExtension: String, exists: (URL) -> Bool) -> URL {
        var url = directory.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        var n = 2
        while exists(url) {
            url = directory.appendingPathComponent("\(baseName) \(n)").appendingPathExtension(fileExtension)
            n += 1
        }
        return url
    }
}
