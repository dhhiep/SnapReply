import XCTest
@testable import SnapReply

final class LanguageTests: XCTestCase {
    private let ja = OutputLanguage.named("ja", fallback: .vietnamese)
    private let vi = OutputLanguage.vietnamese
    private let en = OutputLanguage.englishLanguage

    private func withLanguages(explain: String, reply: String, _ body: () -> Void) {
        let d = UserDefaults.standard
        let saved = (d.object(forKey: OutputLanguage.explainKey), d.object(forKey: OutputLanguage.replyKey))
        defer {
            if let v = saved.0 { d.set(v, forKey: OutputLanguage.explainKey) } else { d.removeObject(forKey: OutputLanguage.explainKey) }
            if let v = saved.1 { d.set(v, forKey: OutputLanguage.replyKey) } else { d.removeObject(forKey: OutputLanguage.replyKey) }
        }
        d.set(explain, forKey: OutputLanguage.explainKey)
        d.set(reply, forKey: OutputLanguage.replyKey)
        body()
    }

    func testLanguageListIsSaneAndLookupFallsBack() {
        let codes = OutputLanguage.all.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count, "codes must be unique")
        XCTAssertTrue(codes.contains("ja") && codes.contains("vi") && codes.contains("en"))
        XCTAssertEqual(OutputLanguage.named("ja", fallback: .vietnamese).english, "Japanese")
        XCTAssertEqual(OutputLanguage.named("xx", fallback: .vietnamese).code, "vi")
        XCTAssertEqual(OutputLanguage.named(nil, fallback: .englishLanguage).code, "en")
        XCTAssertEqual(ja.display, "日本語 (Japanese)")
        XCTAssertEqual(en.display, "English")
    }

    func testDefaultsAreVietnameseExplainEnglishReply() {
        let d = UserDefaults.standard
        let saved = (d.object(forKey: OutputLanguage.explainKey), d.object(forKey: OutputLanguage.replyKey))
        d.removeObject(forKey: OutputLanguage.explainKey); d.removeObject(forKey: OutputLanguage.replyKey)
        defer {
            if let v = saved.0 { d.set(v, forKey: OutputLanguage.explainKey) }
            if let v = saved.1 { d.set(v, forKey: OutputLanguage.replyKey) }
        }
        XCTAssertEqual(OutputLanguage.explain.code, "vi")
        XCTAssertEqual(OutputLanguage.reply.code, "en")
    }

    func testReadingPromptFollowsExplainLanguage() {
        let gist = PromptLibrary.translateSystem(mode: .gist, explain: ja)
        XCTAssertTrue(gist.contains("Always answer in Japanese"))
        XCTAssertTrue(gist.contains("GIST") && gist.contains("in Japanese"))
        XCTAssertFalse(gist.contains("mình/bạn"), "Vietnamese-only hints must not leak into other languages")
        let full = PromptLibrary.translateSystem(mode: .full, explain: ja)
        XCTAssertTrue(full.contains("a Japanese translation"))
        XCTAssertTrue(PromptLibrary.translateSystem(mode: .gist, explain: vi).contains("mình/bạn"))
    }

    func testDraftPromptWritesReplyInReplyLanguageAndExplainsInExplainLanguage() {
        // explain Japanese, reply English: the user's example
        let p = PromptLibrary.draftSystem(style: ReplyStyle(), explain: ja, reply: en)
        XCTAssertTrue(p.contains("replies in English for a professional whose own language is Japanese"))
        XCTAssertTrue(p.contains("translation of that option into Japanese"))
        XCTAssertTrue(p.contains("use contractions"))
        XCTAssertTrue(p.contains("Could you"))

        // explain Vietnamese, reply Japanese
        let q = PromptLibrary.draftSystem(style: ReplyStyle(), explain: vi, reply: ja)
        XCTAssertTrue(q.contains("replies in Japanese"))
        XCTAssertTrue(q.contains("into Vietnamese"))
        XCTAssertTrue(q.contains("です・ます"))
        XCTAssertFalse(q.contains("use contractions"), "contractions are English-only")
        XCTAssertFalse(q.contains("Could you"))

        // same language both sides: back-translation becomes a plain-words paraphrase
        XCTAssertTrue(PromptLibrary.draftSystem(style: ReplyStyle(), explain: en, reply: en).contains("same language"))
    }

    func testDraftUserTextMentionsExplainLanguage() {
        let t = PromptLibrary.draftUserText(idea: "chiều nay gửi", context: nil, ocrText: "Could you send it?", explain: ja)
        XCTAssertTrue(t.contains("any language, usually Japanese"))
        XCTAssertTrue(t.contains("Could you send it?"))
    }

    func testOtherPromptsFollowTheSettings() {
        withLanguages(explain: "ja", reply: "ko") {
            XCTAssertTrue(PromptLibrary.chatSystem.contains("Answer in Japanese"))
            XCTAssertTrue(PromptLibrary.discussSystem.contains("Answer in Japanese"))
            XCTAssertTrue(PromptLibrary.summarySystem.contains("Write in Japanese"))
            XCTAssertTrue(PromptLibrary.scoutSystem.contains("answer in Japanese"))
            XCTAssertTrue(PromptLibrary.titleSystem.contains("in Japanese"))
            XCTAssertTrue(PromptLibrary.polishSystem.contains("polish Korean"))
            XCTAssertTrue(PromptLibrary.polishSystem.contains("into Japanese"))
            XCTAssertTrue(PromptLibrary.rewriteSystem.contains("rewrite one Korean reply"))
        }
        withLanguages(explain: "vi", reply: "en") {
            XCTAssertTrue(PromptLibrary.chatSystem.contains("Answer in Vietnamese"))
            XCTAssertTrue(PromptLibrary.polishSystem.contains("polish English"))
        }
    }
}
