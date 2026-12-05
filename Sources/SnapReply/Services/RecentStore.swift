import Foundation

struct ReplyOption: Codable, Equatable {
    var textEn: String
    var backTranslationVi: String
}

struct RecentEntry: Codable, Identifiable {
    var id: UUID
    var date: Date
    var translation: String
    var notes: [String]
    var idea: String
    var options: [ReplyOption]
    var imageFile: String?

    var title: String {
        let first = options.first?.textEn ?? translation
        let t = first.replacingOccurrences(of: "\n", with: " ")
        return t.count > 48 ? String(t.prefix(48)) + "…" : t
    }
}

/// Keeps the 10 most recent Quick Reply results (FIFO) on disk.
final class RecentStore {
    static let shared = RecentStore()
    static let limit = 10

    private let dir: URL
    private var indexURL: URL { dir.appendingPathComponent("recent.json") }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("SnapReply/recent", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func all() -> [RecentEntry] {
        guard let d = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([RecentEntry].self, from: d) else { return [] }
        return list
    }

    func add(_ entry: RecentEntry, imageURL: URL?) {
        var e = entry
        if let imageURL {
            let name = "\(e.id.uuidString).png"
            try? FileManager.default.copyItem(at: imageURL, to: dir.appendingPathComponent(name))
            e.imageFile = name
        }
        var list = all()
        list.removeAll { $0.id == e.id }
        list.insert(e, at: 0)
        while list.count > Self.limit {
            let old = list.removeLast()
            if let f = old.imageFile { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        }
        try? JSONEncoder().encode(list).write(to: indexURL, options: .atomic)
    }

    func imageURL(for entry: RecentEntry) -> URL? {
        guard let f = entry.imageFile else { return nil }
        let u = dir.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func clear() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}
