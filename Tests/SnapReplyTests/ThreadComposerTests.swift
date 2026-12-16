import XCTest
@testable import SnapReply

final class ThreadComposerTests: XCTestCase {
    // MARK: Slash suggestions

    func testSlashAloneListsEveryCommand() {
        XCTAssertEqual(SlashCommand.suggestions(for: "/"), SlashCommand.allCases)
    }

    func testSuggestionsFilterByPrefixAndStopAfterASpace() {
        XCTAssertEqual(SlashCommand.suggestions(for: "/dr"), [.draft])
        XCTAssertEqual(SlashCommand.suggestions(for: "/P"), [.polish])
        XCTAssertEqual(SlashCommand.suggestions(for: "/s"), [.scout])
        XCTAssertEqual(SlashCommand.suggestions(for: "/zzz"), [])
        XCTAssertEqual(SlashCommand.suggestions(for: "/draft "), [])
        XCTAssertEqual(SlashCommand.suggestions(for: "hello /dr"), [])
    }

    // MARK: Routing: plain text drafts

    func testPlainTextDraftsWhenThreadHasACapture() {
        XCTAssertEqual(ThreadRoute.route("tell them I can do Friday", hasCapture: true), .draft("tell them I can do Friday"))
    }

    func testPlainTextChatsWhenThereIsNothingToAnswer() {
        XCTAssertEqual(ThreadRoute.route("tell them I can do Friday", hasCapture: false), .chat("tell them I can do Friday"))
    }

    func testCommandsRouteWithTheirArgument() {
        XCTAssertEqual(ThreadRoute.route("/chat what does FF mean?", hasCapture: true), .chat("what does FF mean?"))
        XCTAssertEqual(ThreadRoute.route("/DRAFT yes please", hasCapture: false), .draft("yes please"))
        XCTAssertEqual(ThreadRoute.route("/polish I am not sure", hasCapture: true), .polish("I am not sure"))
        XCTAssertEqual(ThreadRoute.route("/scout where is refund?", hasCapture: true), .scout("where is refund?"))
        XCTAssertEqual(ThreadRoute.route("/draft\nline two", hasCapture: true), .draft("line two"))
    }

    func testCommandWithoutArgumentAsksForOneAndBlankIsIgnored() {
        XCTAssertEqual(ThreadRoute.route("/scout", hasCapture: true), .missingArgument(.scout))
        XCTAssertEqual(ThreadRoute.route("  /chat  ", hasCapture: true), .missingArgument(.chat))
        XCTAssertNil(ThreadRoute.route("   ", hasCapture: true))
    }

    func testUnknownSlashWordIsJustText() {
        XCTAssertEqual(ThreadRoute.route("/unknown thing", hasCapture: true), .draft("/unknown thing"))
    }

    // MARK: Markdown in answers

    func testBoldMarkersAreRenderedNotShown() {
        let s = "Bạn có thể trả lời:\n\n**\u{201C}I'm not sure whether we'll need design support.\u{201D}**\n\nNhắc lại: gõ **`/draft <ý bạn>`** để soạn."
        let rendered = String(ChatMarkdown.attributed(s).characters)
        XCTAssertFalse(rendered.contains("**"))
        XCTAssertTrue(rendered.contains("I'm not sure whether we'll need design support."))
        XCTAssertTrue(rendered.contains("/draft <ý bạn>"))
        XCTAssertTrue(rendered.contains("\n\n"))            // paragraph breaks survive
    }

    func testPlainTextStaysPlain() {
        XCTAssertEqual(String(ChatMarkdown.attributed("just text, 2 * 3").characters), "just text, 2 * 3")
    }

    // MARK: Draft prompt: reply TO the sender

    func testDraftPromptTellsTheModelWhoIsWho() {
        let sys = PromptLibrary.draftSystem(style: ReplyStyle(), explain: .vietnamese, reply: .englishLanguage)
        XCTAssertTrue(sys.contains("written by the OTHER person"))
        XCTAssertTrue(sys.contains("NEVER repeat, paraphrase, agree with or summarize the sender's own message"))
        XCTAssertTrue(sys.contains("reply for me"))                       // a content-free idea means: answer the message yourself
        XCTAssertTrue(sys.contains("do not make the answer up"))          // no invented times, numbers or decisions
    }

    func testDraftUserTextLabelsTheCaptureAsTheOtherPersonsMessage() {
        let t = PromptLibrary.draftUserText(idea: "trả lời giúp tôi", context: nil, ocrText: "Sonia: thank you!", explain: .vietnamese)
        XCTAssertTrue(t.contains("from the other person"))
        XCTAssertTrue(t.contains("trả lời giúp tôi"))
        XCTAssertTrue(t.contains("Sonia: thank you!"))
    }
}

