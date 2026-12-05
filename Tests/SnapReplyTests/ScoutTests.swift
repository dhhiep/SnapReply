import SwiftData
import XCTest
@testable import SnapReply

@MainActor
final class ScoutTests: XCTestCase {
    private func makeStore() throws -> ThreadStore {
        let schema = Schema([ChatThread.self, ChatMessage.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ThreadStore(container: container, imagesDir: FileManager.default.temporaryDirectory.appendingPathComponent("scout-\(UUID().uuidString)"))
    }

    func testScoutNeedsAttachedFolder() throws {
        let store = try makeStore()
        let c = ThreadsController()
        c.storeOverride = store
        let t = store.createThread()
        c.send("/scout refund xử lý ở đâu?", in: t)
        guard case .failed(let msg)? = c.draftState[t.id] else { return XCTFail("expected a failure asking to attach a folder") }
        XCTAssertTrue(msg.contains("Scout"))
        XCTAssertTrue(t.messages.isEmpty, "nothing must be stored when scout cannot run")
    }

    func testScoutWithoutQuestionShowsUsage() throws {
        let store = try makeStore()
        let c = ThreadsController()
        c.storeOverride = store
        let t = store.createThread()
        c.send("/scout", in: t)
        guard case .failed(let msg)? = c.draftState[t.id] else { return XCTFail() }
        XCTAssertTrue(msg.contains("/scout"))
    }

    func testAttachAndDetachFolders() throws {
        let store = try makeStore()
        let c = ThreadsController()
        c.storeOverride = store
        let t = store.createThread()
        c.setScoutFolder("/a", attached: true, on: t)
        c.setScoutFolder("/b", attached: true, on: t)
        c.setScoutFolder("/a", attached: true, on: t)          // no duplicate
        XCTAssertEqual(t.scoutFolders, ["/a", "/b"])
        c.setScoutFolder("/a", attached: false, on: t)
        XCTAssertEqual(t.scoutFolders, ["/b"])
    }

    func testScoutResultFeedsContextAndExport() throws {
        let store = try makeStore()
        let t = store.createThread()
        let m = ChatMessage(kind: .scout)
        store.context.insert(m)
        m.thread = t
        m.idea = "refund bao nhiêu ngày?"
        m.content = "30 ngày — src/orders.py:3"
        m.notes = ["demo"]
        let ctx = ThreadContextBuilder.build(ThreadContextBuilder.items(from: t.messages))
        XCTAssertEqual(ctx, "[Code investigation] Q: refund bao nhiêu ngày?\nA: 30 ngày — src/orders.py:3")
        let md = ThreadMarkdownExporter.markdown(for: t)
        XCTAssertTrue(md.contains("### Scout"))
        XCTAssertTrue(md.contains("Question: refund bao nhiêu ngày?"))
        XCTAssertTrue(md.contains("Folders: demo"))
        XCTAssertTrue(md.contains("src/orders.py:3"))
    }

    func testDenyRulesCoverTheUsualSecrets() {
        let rules = ScoutPolicy.claudeDenyRules.joined(separator: " ")
        for needle in [".env", ".pem", ".key", "id_rsa", "credentials", "secrets", ".ssh", ".aws"] {
            XCTAssertTrue(rules.contains(needle), "missing deny rule for \(needle)")
        }
        XCTAssertTrue(ScoutPolicy.claudeDenyRules.allSatisfy { $0.hasPrefix("Read(") })
    }
}
