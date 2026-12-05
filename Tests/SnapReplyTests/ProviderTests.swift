import XCTest
@testable import SnapReply

final class ProviderTests: XCTestCase {
    func testParseOptionsFromFencedJSON() {
        let text = "Here you go:\n```json\n{\"options\":[{\"text_en\":\"Sure, I'll send it.\",\"back_translation_vi\":\"Được, mình sẽ gửi.\"},{\"text_en\":\"Thanks!\",\"back_translation_vi\":\"Cảm ơn!\"}]}\n```"
        let opts = LLMRouter.parseOptions(jsonFrom: text)
        XCTAssertEqual(opts?.count, 2)
        XCTAssertEqual(opts?.first?.textEn, "Sure, I'll send it.")
        XCTAssertEqual(opts?.last?.backTranslationVi, "Cảm ơn!")
    }

    func testParseOptionsRejectsGarbage() {
        XCTAssertNil(LLMRouter.parseOptions(jsonFrom: "no json here"))
        XCTAssertNil(LLMRouter.parseOptions(jsonFrom: "{\"options\":[]}"))
        XCTAssertNil(LLMRouter.parseOptions(["options": [["text_en": ""]]]))
    }

    func testModelLabel() {
        XCTAssertEqual(ProviderSelection(provider: .claude, model: ProviderID.defaultModel).label, "Claude Code")
        XCTAssertEqual(ProviderSelection(provider: .openai, model: "gpt-4.1").label, "OpenAI API · gpt-4.1")
    }

    func testCLIRunnerCapturesOutputExitCodeAndStdin() async throws {
        let r = try await CLIRunner.run("/bin/sh", args: ["-c", "cat; echo err >&2; exit 3"], stdin: "hello")
        XCTAssertEqual(r.out, "hello")
        XCTAssertEqual(r.err.trimmingCharacters(in: .whitespacesAndNewlines), "err")
        XCTAssertEqual(r.code, 3)
    }

    func testCLIRunnerTimeout() async {
        do {
            _ = try await CLIRunner.run("/bin/sleep", args: ["5"], timeout: 0.5)
            XCTFail("expected timeout")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("0") || !error.localizedDescription.isEmpty)
        }
    }

    func testCLIRunnerHandlesLargeStderrWithoutDeadlock() async throws {
        let r = try await CLIRunner.run("/bin/sh", args: ["-c", "head -c 300000 /dev/zero | tr '\\0' x >&2; echo done"], timeout: 20)
        XCTAssertEqual(r.out.trimmingCharacters(in: .whitespacesAndNewlines), "done")
        XCTAssertEqual(r.err.count, 300000)
    }

    func testContextIncludesChatNotes() {
        let s = ThreadContextBuilder.build([.theirs("A"), .note("deadline lùi sang T6"), .assistant("Đã hiểu")])!
        XCTAssertEqual(s, "[Them, summary] A\n[Me → assistant] deadline lùi sang T6\n[Assistant] Đã hiểu")
    }
}

final class CodexModelsTests: XCTestCase {
    func testParsesOnlyListedModels() {
        let json = #"{"fetched_at":"x","models":[{"slug":"gpt-6.2-sol","visibility":"list"},{"slug":"gpt-5.6-sol","visibility":"hide"},{"slug":"gpt-6-luna","visibility":"list"},{"visibility":"list"}]}"#
        XCTAssertEqual(CodexModels.parse(Data(json.utf8)), ["gpt-6.2-sol", "gpt-6-luna"])
    }

    func testBadJSONGivesEmpty() {
        XCTAssertTrue(CodexModels.parse(Data("nope".utf8)).isEmpty)
    }

    func testCLIErrorSummaryPrefersErrorLinesAndDedupes() {
        let r = CLIRunner.Result(code: 1, out: "", err: "My message:\nlong echoed prompt\nwarning: metadata not found\nERROR: The 'gpt-5' model is not supported.\nERROR: The 'gpt-5' model is not supported.\n")
        XCTAssertEqual(CLIError.summary(r), "ERROR: The 'gpt-5' model is not supported.")
    }
}
