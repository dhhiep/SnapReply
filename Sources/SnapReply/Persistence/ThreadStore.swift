import Foundation
import SwiftData

/// Owns the SwiftData container and the image files that belong to threads.
@MainActor
final class ThreadStore {
    static let shared = ThreadStore()

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let imagesDir: URL

    /// Designated init (tests pass an in-memory container and a temp images folder).
    init(container: ModelContainer, imagesDir: URL) {
        self.container = container
        self.imagesDir = imagesDir
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
    }

    private convenience init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SnapReply", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: base.appendingPathComponent("threads.store")))
        } catch {
            NSLog("SnapReply: could not open thread store (\(error)); falling back to memory")
            container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
        self.init(container: container, imagesDir: base.appendingPathComponent("images", isDirectory: true))
    }

    // MARK: Threads

    func newThreadTitle() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return tr("Thread mới · ", "New thread · ") + f.string(from: Date())
    }

    @discardableResult
    func createThread() -> ChatThread {
        let t = ChatThread(title: newThreadTitle())
        context.insert(t)
        save()
        return t
    }

    func recentThreads(limit: Int) -> [ChatThread] {
        var d = FetchDescriptor<ChatThread>(predicate: #Predicate { !$0.archived },
                                            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        d.fetchLimit = limit
        return (try? context.fetch(d)) ?? []
    }

    func rename(_ thread: ChatThread, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        thread.title = t
        thread.titleIsUserSet = true
        save()
    }

    func delete(_ thread: ChatThread) {
        try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(thread.id.uuidString))
        context.delete(thread)
        save()
    }

    func save() { try? context.save() }

    // MARK: Images

    /// Copies a capture into the thread's image folder; returns the relative path.
    func storeImage(_ url: URL, threadID: UUID) -> String? {
        let dir = imagesDir.appendingPathComponent(threadID.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).png"
        do {
            try FileManager.default.copyItem(at: url, to: dir.appendingPathComponent(name))
            return "\(threadID.uuidString)/\(name)"
        } catch { return nil }
    }

    func imageURL(_ relative: String?) -> URL? {
        guard let relative else { return nil }
        let u = imagesDir.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Deletes screenshots older than `days` (text stays). days <= 0 keeps everything.
    func purgeImages(olderThanDays days: Int) {
        guard days > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        guard let all = try? context.fetch(FetchDescriptor<ChatMessage>()) else { return }
        for m in all where m.createdAt < cutoff {
            guard let rel = m.imageFile else { continue }
            try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(rel))
            m.imageFile = nil
        }
        save()
    }
}
