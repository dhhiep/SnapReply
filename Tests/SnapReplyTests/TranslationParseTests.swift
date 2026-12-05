import XCTest
@testable import SnapReply

final class TranslationParseTests: XCTestCase {
    func testBodyAndNotes() {
        let raw = "Sonia hỏi ngày deploy là 8/12 hay 3/12.\n---\n- EOD = cuối ngày\n- haha = giọng nhẹ nhàng"
        let p = TranslationParse(raw: raw)
        XCTAssertEqual(p.body, "Sonia hỏi ngày deploy là 8/12 hay 3/12.")
        XCTAssertEqual(p.notes, ["EOD = cuối ngày", "haha = giọng nhẹ nhàng"])
    }

    func testStreamingPartialBody() {
        let p = TranslationParse(raw: "Xin chào")
        XCTAssertEqual(p.body, "Xin chào")
        XCTAssertTrue(p.notes.isEmpty)
    }

    func testHalfStreamedSeparatorIsHidden() {
        XCTAssertEqual(TranslationParse(raw: "Nội dung\n-").body, "Nội dung")
        XCTAssertEqual(TranslationParse(raw: "Nội dung\n--").body, "Nội dung")
    }

    func testBodyStartingWithLIsNotSwallowed() {
        XCTAssertEqual(TranslationParse(raw: "Lan hỏi về deadline").body, "Lan hỏi về deadline")
    }

    func testEmpty() {
        let p = TranslationParse(raw: "")
        XCTAssertEqual(p.body, "")
        XCTAssertTrue(p.notes.isEmpty)
    }
}

final class ShortcutTests: XCTestCase {
    func testLabel() {
        XCTAssertEqual(HotkeyAction.quickReply.defaultShortcut.label, "⌥⇧R")
    }
}
