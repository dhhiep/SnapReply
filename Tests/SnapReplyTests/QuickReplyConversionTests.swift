import SwiftData
import XCTest
@testable import SnapReply

@MainActor
final class QuickReplyConversionTests: XCTestCase {
    private func makeController() throws -> (ThreadsController, ThreadStore) {
        let schema = Schema([ChatThread.self, ChatMessage.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("snapreply-test-\(UUID().uuidString)")
        let store = ThreadStore(container: container, imagesDir: dir)
        let c = ThreadsController()
        c.storeOverride = store
        return (c, store)
    }

    private func tempPNG() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("qr-\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: u)
        return u
    }

    func testConvertsSessionIntoOrderedThread() throws {
        let (c, store) = try makeController()
        let snap = QuickReplySnapshot(
            imageURL: try tempPNG(), ocrText: "Could you send the spec?", translation: "Sonia nhờ gửi spec.", notes: ["EOD = cuối ngày"],
            translationDone: true,
            chat: [DiscussTurn(role: .me, text: "Sonia là PM"), DiscussTurn(role: .assistant, text: "Đã hiểu", via: "OpenAI API")],
            idea: "chiều nay gửi", options: [ReplyOption(textEn: "Sure, this afternoon.", backTranslationVi: "Được, chiều nay.")],
            copiedIndex: 0, draftVia: "OpenAI API")
        let thread = c.importQuickReply(snap, into: nil)

        XCTAssertEqual(c.selectedThreadID, thread.id)
        let kinds = thread.sortedMessages.map(\.kind)
        XCTAssertEqual(kinds, [.capture, .chatUser, .chatAssistant, .reply])

        let capture = thread.sortedMessages[0]
        XCTAssertEqual(capture.explanation, "Sonia nhờ gửi spec.")
        XCTAssertEqual(capture.ocrText, "Could you send the spec?")
        XCTAssertNotNil(store.imageURL(capture.imageFile), "image must be copied into the thread folder")

        XCTAssertEqual(thread.sortedMessages[1].content, "Sonia là PM")
        XCTAssertEqual(thread.sortedMessages[2].viaLabel, "OpenAI API")
        let reply = thread.sortedMessages[3]
        XCTAssertTrue(reply.sent)
        XCTAssertEqual(reply.chosenIndex, 0)
        XCTAssertEqual(reply.idea, "chiều nay gửi")
    }

    func testAppendsToExistingThreadAfterItsMessages() throws {
        let (c, store) = try makeController()
        let existing = store.createThread()
        let first = QuickReplySnapshot(imageURL: try tempPNG(), ocrText: "a", translation: "A", notes: [], translationDone: true,
                                       chat: [], idea: "", options: [], copiedIndex: nil, draftVia: "")
        c.importQuickReply(first, into: existing)
        let second = QuickReplySnapshot(imageURL: try tempPNG(), ocrText: "b", translation: "B", notes: [], translationDone: true,
                                        chat: [DiscussTurn(role: .me, text: "x")], idea: "", options: [], copiedIndex: nil, draftVia: "")
        let t = c.importQuickReply(second, into: existing)
        XCTAssertEqual(t.id, existing.id)
        XCTAssertEqual(t.sortedMessages.map(\.kind), [.capture, .capture, .chatUser])
        XCTAssertEqual(t.sortedMessages[1].ocrText, "b")
    }

    func testUnsentDraftIsNotMarkedSent() throws {
        let (c, _) = try makeController()
        let snap = QuickReplySnapshot(imageURL: nil, ocrText: "", translation: "", notes: [], translationDone: false,
                                      chat: [], idea: "ok", options: [ReplyOption(textEn: "Ok.", backTranslationVi: "Ok.")],
                                      copiedIndex: nil, draftVia: "")
        let t = c.importQuickReply(snap, into: nil)
        XCTAssertEqual(t.sortedMessages.map(\.kind), [.reply])
        XCTAssertFalse(t.sortedMessages[0].sent)
        XCTAssertEqual(t.sortedMessages[0].chosenIndex, -1)
    }
}
