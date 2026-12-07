import SwiftData
import XCTest
@testable import SnapReply

final class MeetingTests: XCTestCase {
    private let sr = Int(AudioChunker.sampleRate)

    private func tone(_ seconds: Double, amp: Float = 0.2) -> [Float] {
        (0..<Int(seconds * Double(sr))).map { amp * sin(Float($0) * 0.05) }
    }
    private func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * Double(sr))) }

    // MARK: Chunker

    func testSilenceOnlyProducesNothing() {
        var c = AudioChunker()
        XCTAssertTrue(c.feed(silence(10)).isEmpty)
        XCTAssertNil(c.flush())
    }

    func testCutsAtPauseAndKeepsStartOffset() {
        var c = AudioChunker()
        var chunks = c.feed(silence(2))
        chunks += c.feed(tone(4))
        chunks += c.feed(silence(1))          // pause ends the chunk
        chunks += c.feed(tone(4))
        chunks += c.feed(silence(1))
        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].startSeconds, 2, accuracy: 0.15)
        XCTAssertEqual(chunks[0].duration, 4.6, accuracy: 0.3)       // speech + the silence that closed it
        XCTAssertEqual(chunks[1].startSeconds, 7, accuracy: 0.2)
    }

    func testShortBurstWaitsForMinimumLength() {
        var c = AudioChunker()
        var out = c.feed(tone(0.8))
        out += c.feed(silence(0.5))             // < minSeconds: keeps going
        XCTAssertTrue(out.isEmpty)
        XCTAssertNotNil(c.flush())
    }

    func testForceCutsLongSpeech() {
        var c = AudioChunker()
        let out = c.feed(tone(20))
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].duration, 8, accuracy: 0.2)
    }

    func testFlushDropsTinyTail() {
        var c = AudioChunker()
        _ = c.feed(tone(0.3))
        XCTAssertNil(c.flush())
    }

    func testResampleTo24kPcm16() {
        let d = OpenAIRealtimeEngine.pcm16At24k(from: [Float](repeating: 0.5, count: 160))
        XCTAssertEqual(d.count, 240 * 2)
        XCTAssertEqual(d.withUnsafeBytes { $0.load(as: Int16.self) }, Int16(0.5 * Float(Int16.max)))
    }

    // MARK: WAV + request

    func testWAVHeader() {
        let d = WAVEncoder.data(samples: [0, 0.5, -0.5, 1])
        XCTAssertEqual(String(decoding: d.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: d[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(d.count, 44 + 8)
    }

    func testMultipartRequestHasFieldsAndFile() {
        let req = OpenAITranscriber.makeRequest(url: URL(string: "https://x.test/a")!, key: "k", model: "gpt-4o-transcribe",
                                                wav: Data([1, 2, 3]), language: "ja", prompt: "prev")
        let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\ngpt-4o-transcribe"))
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nja"))
        XCTAssertTrue(body.contains("name=\"prompt\"\r\n\r\nprev"))
        XCTAssertTrue(body.contains("filename=\"chunk.wav\""))
        XCTAssertTrue(req.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
    }

    func testAutoLanguageOmitsLanguageField() {
        let req = OpenAITranscriber.makeRequest(url: URL(string: "https://x.test/a")!, key: "k", model: "m",
                                                wav: Data(), language: nil, prompt: "")
        XCTAssertFalse(String(decoding: req.httpBody ?? Data(), as: UTF8.self).contains("name=\"language\""))
    }

    func testParseAndIsoCode() throws {
        XCTAssertEqual(try OpenAITranscriber.parse(Data(#"{"text":"hello"}"#.utf8)), "hello")
        XCTAssertThrowsError(try OpenAITranscriber.parse(Data("{}".utf8)))
        XCTAssertEqual(OpenAITranscriber.isoCode(for: "zh-Hans"), "zh")
        XCTAssertEqual(OpenAITranscriber.isoCode(for: "ja"), "ja")
    }

    // MARK: Export

    @MainActor
    func testExportModesAndTimestamps() throws {
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let s = TranscriptSession(title: "1:1 with lead")
        s.sourceLanguage = "ja"
        s.totalSeconds = 3725
        s.summary = "**Summary:** ok"
        container.mainContext.insert(s)
        let a = TranscriptSegment(start: 7, end: 12, original: "こんにちは")
        a.translation = "Xin chào"
        let b = TranscriptSegment(start: 3700, end: 3710, original: "よろしく")
        container.mainContext.insert(a); container.mainContext.insert(b)
        a.session = s; b.session = s

        let both = MeetingExporter.markdown(for: s, mode: .both)
        XCTAssertTrue(both.contains("`[0:07]` こんにちは"))
        XCTAssertTrue(both.contains("  - Xin chào"))
        XCTAssertTrue(both.contains("`[1:01:40]` よろしく"))
        XCTAssertTrue(both.contains("  - _(not translated)_"))
        XCTAssertTrue(both.contains("## Summary"))
        XCTAssertTrue(both.contains("source: Japanese"))

        let orig = MeetingExporter.markdown(for: s, mode: .original)
        XCTAssertFalse(orig.contains("Xin chào"))
        let trans = MeetingExporter.markdown(for: s, mode: .translation)
        XCTAssertTrue(trans.contains("`[0:07]` Xin chào"))
        XCTAssertFalse(trans.contains("こんにちは"))
        XCTAssertEqual(MeetingExporter.fileName(for: s, mode: .translation), "1-1 with lead-translation.md")
        XCTAssertEqual(MeetingExporter.clock(59.9), "0:59")
    }

    @MainActor
    func testSummaryTranscriptKeepsNewestWhenOverBudget() throws {
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let s = TranscriptSession(title: "t")
        container.mainContext.insert(s)
        for i in 0..<50 {
            let seg = TranscriptSegment(start: Double(i), end: Double(i) + 1, original: "line \(i) " + String(repeating: "x", count: 40))
            container.mainContext.insert(seg); seg.session = s
        }
        let text = MeetingPrompts.transcriptForSummary(s, budget: 500)
        XCTAssertTrue(text.hasPrefix("(earlier part omitted)"))
        XCTAssertTrue(text.contains("line 49"))
        XCTAssertFalse(text.contains("line 0 "))
    }

    @MainActor
    func testOpenQuestionsAreBilingualOnlyWhenLanguagesDiffer() throws {
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let s = TranscriptSession(title: "t")
        s.sourceLanguage = "ja"
        s.targetLanguage = "vi"
        container.mainContext.insert(s)
        XCTAssertEqual(MeetingPrompts.askBackLanguage(for: s), "Japanese")
        let prompt = MeetingPrompts.summarySystem(target: s.target, askBack: "Japanese")
        XCTAssertTrue(prompt.contains("TWO lines"))
        XCTAssertTrue(prompt.contains("in Japanese"))
        s.sourceLanguage = "vi"                                       // same as the target: one language is enough
        XCTAssertNil(MeetingPrompts.askBackLanguage(for: s))
        XCTAssertFalse(MeetingPrompts.summarySystem(target: s.target).contains("TWO lines"))
    }

    @MainActor
    func testClearScreenHidesOldKeepsNewAndScopesSummary() throws {
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let s = TranscriptSession(title: "t")
        container.mainContext.insert(s)
        let now = Date()
        func add(_ start: Double, _ text: String, at: Date) {
            let seg = TranscriptSegment(start: start, end: start + 5, original: text)
            seg.createdAt = at
            container.mainContext.insert(seg); seg.session = s
        }
        add(0, "ticket one a", at: now.addingTimeInterval(-60))
        add(120, "ticket one b", at: now.addingTimeInterval(-30))
        let c = MeetingsController.shared
        c.showFull(s)
        XCTAssertEqual(c.visibleSegments(s).count, 2)

        c.clearScreen(s)                                              // switching to ticket two
        XCTAssertEqual(c.visibleSegments(s).count, 0)
        add(300, "ticket two a", at: Date().addingTimeInterval(1))    // lines that arrive afterwards show up as usual
        add(310, "ticket two b", at: Date().addingTimeInterval(2))
        XCTAssertEqual(c.visibleSegments(s).map(\.original), ["ticket two a", "ticket two b"])
        XCTAssertEqual(s.segments.count, 4)                           // nothing deleted

        let cut = c.viewFrom[s.id]
        let text = MeetingPrompts.transcriptForSummary(s, since: cut)
        XCTAssertTrue(text.contains("ticket two"))
        XCTAssertFalse(text.contains("ticket one"))
        XCTAssertTrue(MeetingPrompts.transcriptForSummary(s).contains("ticket one a"))   // full scope still sees everything

        s.summaryFromOffset = 300
        s.summary = "x"
        let md = MeetingExporter.markdown(for: s, mode: .original)
        XCTAssertTrue(md.contains("## Summary (from 5:00 on)"))
        XCTAssertTrue(md.contains("ticket one a"))                    // export keeps the full transcript

        c.showFull(s)
        XCTAssertEqual(c.visibleSegments(s).count, 4)
    }

    @MainActor
    func testClearSummaryKeepsTranscript() throws {
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let s = TranscriptSession(title: "t")
        s.summary = "old summary"; s.summaryVia = "OpenAI"; s.summaryFromOffset = 300; s.summaryFromAt = 123
        container.mainContext.insert(s)
        let seg = TranscriptSegment(start: 0, end: 5, original: "hello")
        container.mainContext.insert(seg); seg.session = s
        MeetingsController.shared.clearSummary(s)
        XCTAssertTrue(s.summary.isEmpty)
        XCTAssertEqual(s.summaryFromAt, 0)
        XCTAssertEqual(s.segments.count, 1)
    }

    @MainActor
    func testNewLinesStayAtTheEndEvenIfOffsetsRestartLower() throws {
        let schema = Schema([ChatThread.self, ChatMessage.self, TranscriptSession.self, TranscriptSegment.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let s = TranscriptSession(title: "t")
        s.totalSeconds = 178                                        // stale: a recording was cut short before it saved
        container.mainContext.insert(s)
        let t0 = Date()
        func add(_ start: Double, _ text: String, _ at: Double) {
            let seg = TranscriptSegment(start: start, end: start + 3, original: text)
            seg.createdAt = t0.addingTimeInterval(at)
            container.mainContext.insert(seg); seg.session = s
        }
        add(100, "old a", 0); add(470, "old end", 1)
        XCTAssertEqual(s.resumeOffset, 473, accuracy: 0.001)         // not 178: continues after the last stored line
        add(200, "new after resume", 60)                             // an older bug gave such lower offsets
        XCTAssertEqual(s.sortedSegments.map(\.original), ["old a", "old end", "new after resume"])
    }
}
