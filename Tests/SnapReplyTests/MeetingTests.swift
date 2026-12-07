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
}
