import CoreGraphics
import XCTest
@testable import SnapReply

final class ChatSideTaggerTests: XCTestCase {
    /// A line whose box starts at `x0` and ends at `x1`, `y` is the vertical middle (0 = bottom, 1 = top, as Vision reports it).
    private func line(_ text: String, x0: CGFloat, x1: CGFloat, y: CGFloat) -> OCRLine {
        OCRLine(text: text, box: CGRect(x: x0, y: y - 0.01, width: x1 - x0, height: 0.02))
    }

    /// Geometry taken from a Teams capture: their bubbles start at x≈0.09, mine at x≈0.19 and run to the right edge,
    /// and the time above each of my bubbles is right-aligned at x≈0.92.
    private func teamsLike() -> [OCRLine] {
        [
            line("Sonia Du 10:30", x0: 0.077, x1: 0.16, y: 0.90),
            line("thanks, I'll discuss it with Katlyn tomorrow", x0: 0.092, x1: 0.35, y: 0.86),
            line("but that means it's possible to split then?", x0: 0.092, x1: 0.62, y: 0.82),
            line("10:36", x0: 0.92, x1: 0.95, y: 0.76),
            line("I'm not fully sure yet, since I only had a quick look", x0: 0.187, x1: 0.93, y: 0.72),
            line("now", x0: 0.187, x1: 0.21, y: 0.69),
            line("Sonia Du 10:42", x0: 0.077, x1: 0.16, y: 0.55),
            line("oooo good point, that sounds simple", x0: 0.092, x1: 0.33, y: 0.51),
            line("thank you!", x0: 0.092, x1: 0.19, y: 0.47),
        ]
    }

    func testTagsTheirBubblesLeftAndMineRight() {
        let out = ChatSideTagger.tag(teamsLike()).components(separatedBy: "\n")
        XCTAssertEqual(out[0], "[them] Sonia Du 10:30")
        XCTAssertEqual(out[1], "[them] thanks, I'll discuss it with Katlyn tomorrow")
        XCTAssertEqual(out[3], "[me] 10:36")
        XCTAssertEqual(out[4], "[me] I'm not fully sure yet, since I only had a quick look")
        XCTAssertEqual(out[5], "[me] now")
        XCTAssertEqual(out.last, "[them] thank you!")
    }

    func testOutputIsInReadingOrderEvenIfInputIsShuffled() {
        let shuffled = teamsLike().reversed()
        let out = ChatSideTagger.tag(Array(shuffled)).components(separatedBy: "\n")
        XCTAssertEqual(out.first, "[them] Sonia Du 10:30")
        XCTAssertEqual(out.last, "[them] thank you!")
    }

    func testNoTagsWhenOnlyTheOtherPersonIsInTheCapture() {
        let only = [
            line("Sonia Du 10:42", x0: 0.077, x1: 0.16, y: 0.9),
            line("oooo good point, that sounds simple", x0: 0.092, x1: 0.33, y: 0.85),
            line("thank you!", x0: 0.092, x1: 0.19, y: 0.80),
        ]
        XCTAssertEqual(ChatSideTagger.tag(only), "Sonia Du 10:42\noooo good point, that sounds simple\nthank you!")
    }

    func testAnIndentedListIsNotMistakenForMyMessages() {
        let doc = (0..<4).map { line("paragraph \($0)", x0: 0.08, x1: 0.9, y: 0.9 - CGFloat($0) * 0.05) }
            + (0..<3).map { line("  - item \($0)", x0: 0.12, x1: 0.5, y: 0.6 - CGFloat($0) * 0.04) }   // indent of 0.04: below the gap
        XCTAssertFalse(ChatSideTagger.tag(doc).contains("[me]"))
        XCTAssertFalse(ChatSideTagger.tag(doc).contains("[them]"))
    }

    func testTooFewLinesStayUntagged() {
        let few = [line("hi", x0: 0.09, x1: 0.2, y: 0.9), line("hello", x0: 0.6, x1: 0.95, y: 0.8)]
        XCTAssertEqual(ChatSideTagger.tag(few), "hi\nhello")
    }

    func testChatLayoutGuideReachesTheImportantPrompts() {
        XCTAssertTrue(PromptLibrary.chatLayoutGuide.contains("LEFT"))
        XCTAssertTrue(PromptLibrary.chatLayoutGuide.contains("[them]"))
        XCTAssertTrue(PromptLibrary.chatLayoutGuide.contains("NEWEST"))
        XCTAssertTrue(PromptLibrary.draftSystem().contains("CHAT LAYOUT"))
        XCTAssertTrue(PromptLibrary.translateSystem(mode: .gist).contains("CHAT LAYOUT"))
        XCTAssertTrue(PromptLibrary.translateSystem(mode: .full).contains("CHAT LAYOUT"))
        XCTAssertTrue(PromptLibrary.discussSystem.contains("CHAT LAYOUT"))
    }
}
