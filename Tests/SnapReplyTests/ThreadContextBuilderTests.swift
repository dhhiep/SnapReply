import XCTest
@testable import SnapReply

final class ThreadContextBuilderTests: XCTestCase {
    func testNilWhenEmpty() {
        XCTAssertNil(ThreadContextBuilder.build([]))
    }

    func testKeepsOrderOldestFirst() {
        let s = ThreadContextBuilder.build([.theirs("A"), .mine("B"), .theirs("C")])!
        XCTAssertEqual(s, "[Them, summary] A\n[Me, sent] B\n[Them, summary] C")
    }

    func testDropsOldestWhenOverBudget() {
        let items: [ContextItem] = (1...10).map { .theirs("message-\($0)-" + String(repeating: "x", count: 50)) }
        let s = ThreadContextBuilder.build(items, budget: 200)!
        XCTAssertTrue(s.contains("message-10"))
        XCTAssertFalse(s.contains("message-1-"))
        XCTAssertTrue(s.hasPrefix("[Them, summary] message-"))
    }

    func testAlwaysKeepsAtLeastNewestItem() {
        let long = String(repeating: "y", count: 500)
        let s = ThreadContextBuilder.build([.mine("old"), .theirs(long)], budget: 50)!
        XCTAssertTrue(s.contains("[Them, summary] y"))
        XCTAssertFalse(s.contains("old"))
    }
}
