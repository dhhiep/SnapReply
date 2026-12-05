import SwiftData
import XCTest
@testable import SnapReply

@MainActor
final class M3FeatureTests: XCTestCase {
    private func makeStore() throws -> ThreadStore {
        let schema = Schema([ChatThread.self, ChatMessage.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ThreadStore(container: container, imagesDir: FileManager.default.temporaryDirectory.appendingPathComponent("m3-\(UUID().uuidString)"))
    }

    private func add(_ store: ThreadStore, _ thread: ChatThread, _ kind: MessageKind, at t: TimeInterval, _ config: (ChatMessage) -> Void) {
        let m = ChatMessage(kind: kind)
        store.context.insert(m)
        m.thread = thread
        m.createdAt = Date(timeIntervalSince1970: 1_700_000_000 + t)
        config(m)
    }

    // MARK: Pinned context

    func testPinnedMessagesSurviveATinyBudget() throws {
        let store = try makeStore()
        let t = store.createThread()
        add(store, t, .chatUser, at: 1) { $0.content = "Sonia là PM, deadline thứ Sáu"; $0.pinned = true }
        for i in 2...12 { add(store, t, .capture, at: Double(i)) { $0.explanation = "tin \(i) " + String(repeating: "x", count: 80) } }
        let items = ThreadContextBuilder.items(from: t.messages)
        let pinned = ThreadContextBuilder.pinnedLines(from: t.messages)
        let ctx = ThreadContextBuilder.build(items, budget: 400, pinned: pinned)!
        XCTAssertTrue(ctx.hasPrefix("[Pinned] [Me → assistant] Sonia là PM"))
        XCTAssertTrue(ctx.contains("tin 12"))
        XCTAssertFalse(ctx.contains("tin 2 "))
    }

    func testPinnedMessageIsNotDuplicatedInItems() throws {
        let store = try makeStore()
        let t = store.createThread()
        add(store, t, .chatUser, at: 1) { $0.content = "pinned note"; $0.pinned = true }
        XCTAssertTrue(ThreadContextBuilder.items(from: t.messages).isEmpty)
        XCTAssertEqual(ThreadContextBuilder.pinnedLines(from: t.messages), ["[Pinned] [Me → assistant] pinned note"])
    }

    func testSummaryIsPartOfContext() throws {
        let store = try makeStore()
        let t = store.createThread()
        add(store, t, .summary, at: 1) { $0.content = "Thread về deploy 8/12." }
        let ctx = ThreadContextBuilder.build(ThreadContextBuilder.items(from: t.messages))
        XCTAssertEqual(ctx, "[Summary so far] Thread về deploy 8/12.")
    }

    func testPolishMessagesAreNotContext() throws {
        let store = try makeStore()
        let t = store.createThread()
        add(store, t, .polish, at: 1) { $0.idea = "i send tomorrow"; $0.options = [ReplyOption(textEn: "I'll send it tomorrow.", backTranslationVi: "")] }
        XCTAssertNil(ThreadContextBuilder.build(ThreadContextBuilder.items(from: t.messages)))
    }

    // MARK: Markdown export

    func testMarkdownExportCoversEveryKindInOrder() throws {
        let store = try makeStore()
        let t = store.createThread()
        t.title = "Client X / API"
        add(store, t, .capture, at: 1) { $0.explanation = "Sonia hỏi ngày deploy."; $0.notes = ["EOD = cuối ngày"] }
        add(store, t, .chatUser, at: 2) { $0.content = "Sonia là PM"; $0.pinned = true }
        add(store, t, .chatAssistant, at: 3) { $0.content = "Đã hiểu"; $0.viaLabel = "OpenAI API" }
        add(store, t, .reply, at: 4) {
            $0.idea = "chiều nay gửi"
            $0.options = [ReplyOption(textEn: "Sure, this afternoon.", backTranslationVi: "Được, chiều nay."), ReplyOption(textEn: "Thanks!", backTranslationVi: "")]
            $0.sent = true; $0.chosenIndex = 0
        }
        add(store, t, .summary, at: 5) { $0.content = "**Tóm tắt:** ok" }
        add(store, t, .polish, at: 6) { $0.idea = "i send"; $0.options = [ReplyOption(textEn: "I'll send it.", backTranslationVi: "Mình sẽ gửi.")]; $0.notes = ["thêm 'll"] }
        let md = ThreadMarkdownExporter.markdown(for: t)

        XCTAssertTrue(md.hasPrefix("# Client X / API"))
        let order = ["### Capture", "**Me**", "**Assistant** (OpenAI API)", "### Reply", "## Summary", "### Polish"]
        var last = md.startIndex
        for marker in order {
            guard let r = md.range(of: marker, range: last..<md.endIndex) else { return XCTFail("missing/out of order: \(marker)") }
            last = r.upperBound
        }
        XCTAssertTrue(md.contains("- ✅ **Sent:** Sure, this afternoon."))
        XCTAssertTrue(md.contains("  - _Được, chiều nay._"))
        XCTAssertTrue(md.contains("- Thanks!"))
        XCTAssertTrue(md.contains("📌"))
        XCTAssertTrue(md.contains("- 💡 EOD = cuối ngày"))
    }

    func testExportFileNameIsSafe() throws {
        let store = try makeStore()
        let t = store.createThread()
        t.title = "Client X / API: \"v2\"?"
        XCTAssertEqual(ThreadMarkdownExporter.fileName(for: t), "Client X API v2.md")
        t.title = "///"
        XCTAssertEqual(ThreadMarkdownExporter.fileName(for: t), "thread.md")
    }

    // MARK: Parsing

    func testParsePolish() {
        let r = LLMRouter.parsePolish(["polished": "I'll send it tomorrow.", "back_translation_vi": "Mình sẽ gửi.", "notes_vi": ["dùng 'll"]])
        XCTAssertEqual(r, LLMRouter.PolishResult(polished: "I'll send it tomorrow.", backTranslationVi: "Mình sẽ gửi.", notes: ["dùng 'll"]))
        XCTAssertNil(LLMRouter.parsePolish(["polished": ""]))
        XCTAssertNil(LLMRouter.parsePolish([:]))
    }

    func testParseJSONObjectFromFencedText() {
        let d = LLMRouter.parseJSONObject(from: "Here:\n```json\n{\"text_en\":\"Ok.\"}\n```")
        XCTAssertEqual(d?["text_en"] as? String, "Ok.")
        XCTAssertNil(LLMRouter.parseJSONObject(from: "nothing"))
    }

    // MARK: Pin toggle + rewrite state

    func testTogglePinPersistsOnTheMessage() throws {
        let store = try makeStore()
        let c = ThreadsController()
        c.storeOverride = store
        let t = store.createThread()
        add(store, t, .chatUser, at: 1) { $0.content = "x" }
        let m = t.messages[0]
        XCTAssertFalse(m.pinned)
        c.togglePin(m); XCTAssertTrue(m.pinned)
        c.togglePin(m); XCTAssertFalse(m.pinned)
    }
}
