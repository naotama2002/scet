import AppKit
import ShotCore

/// 最近のスクリーンショット（元の画像と注釈）を残しておき、あとから開き直せるようにする。
/// 保存先は ~/Library/Application Support/Shot/Recent。外へは送らない。
final class RecentStore {
    struct Entry {
        var id: UUID
        var date: Date
        var imageURL: URL
        var stateURL: URL
    }

    let directory: URL
    var limit: Int

    init(limit: Int) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        directory = base.appendingPathComponent("Shot/Recent", isDirectory: true)
        self.limit = limit
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func imageURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).png") }
    private func stateURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    /// 元の画像を保存する（撮った直後に一度だけ）。
    func saveImage(_ image: CGImage, id: UUID, pixelsPerPoint: CGFloat) {
        guard limit > 0, let data = ImageUtils.encode(image, format: .png, pixelsPerPoint: pixelsPerPoint) else { return }
        try? data.write(to: imageURL(id), options: .atomic)
        prune()
    }

    func saveState(_ state: EditorState, id: UUID) {
        guard limit > 0, FileManager.default.fileExists(atPath: imageURL(id).path),
              let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL(id), options: .atomic)
    }

    func load(_ id: UUID) -> (CGImage, EditorState?, CGFloat)? {
        let url = imageURL(id)
        guard let image = ImageUtils.load(url: url) else { return nil }
        let state = (try? Data(contentsOf: stateURL(id))).flatMap { try? JSONDecoder().decode(EditorState.self, from: $0) }
        return (image, state, ImageUtils.pixelsPerPoint(url: url))
    }

    /// 新しい順。
    func entries() -> [Entry] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]) else { return [] }
        return files.filter { $0.pathExtension == "png" }.compactMap { url -> Entry? in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return Entry(id: id, date: date, imageURL: url, stateURL: stateURL(id))
        }
        .sorted { $0.date > $1.date }
    }

    func prune() {
        let all = entries()
        guard all.count > limit else { return }
        for entry in all.dropFirst(max(limit, 0)) {
            try? FileManager.default.removeItem(at: entry.imageURL)
            try? FileManager.default.removeItem(at: entry.stateURL)
        }
    }

    func removeAll() {
        for entry in entries() {
            try? FileManager.default.removeItem(at: entry.imageURL)
            try? FileManager.default.removeItem(at: entry.stateURL)
        }
    }
}
