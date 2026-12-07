import XCTest
@testable import SnapReply

final class SpeechQueueTests: XCTestCase {
    func testOrdersBySegmentStartNotArrival() {
        var q = SpeechQueue()
        q.push(order: 5, text: "second")
        q.push(order: 2, text: "first")
        XCTAssertEqual(q.pop()?.text, "first")
        XCTAssertEqual(q.pop()?.text, "second")
        XCTAssertNil(q.pop())
    }

    func testDropsOldestWhenBackedUp() {
        var q = SpeechQueue()
        for i in 0..<6 { q.push(order: Double(i), text: "l\(i)") }
        XCTAssertLessThanOrEqual(q.count, 3)
        XCTAssertEqual(q.pop()?.text, "l4")        // older lines were skipped, the newest are kept
    }

    func testIgnoresBlankAndSpeedsUpWithBacklog() {
        var q = SpeechQueue()
        q.push(order: 1, text: "   ")
        XCTAssertEqual(q.count, 0)
        XCTAssertEqual(SpeechQueue.rate(pending: 0, base: 0.6), 0.6, accuracy: 0.001)
        XCTAssertGreaterThan(SpeechQueue.rate(pending: 2, base: 0.6), SpeechQueue.rate(pending: 1, base: 0.6))
        XCTAssertEqual(SpeechQueue.rate(pending: 50, base: 0.6), 0.72, accuracy: 0.001)   // backlog boost is capped
        XCTAssertLessThanOrEqual(SpeechQueue.rate(pending: 50, base: 0.8), 0.9)
    }

    func testLanguageTags() {
        XCTAssertEqual(SpeechOutput.bcp47(for: "vi"), "vi-VN")
        XCTAssertEqual(SpeechOutput.bcp47(for: "zh-Hans"), "zh-CN")
        XCTAssertEqual(SpeechOutput.bcp47(for: "xx"), "en-US")
    }

    private func w(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }

    func testCutAtLastPunctuationWithinStableWords() {
        let words = w("So what I wanted, to discuss today")
        XCTAssertEqual(PhraseCutter.cut(words: words, alreadySpoken: 0, stableCount: 7), 4)          // "So what I wanted,"
        XCTAssertNil(PhraseCutter.cut(words: words, alreadySpoken: 0, stableCount: 3))               // comma not stable yet, too few words
    }

    func testCutsBeforeAClauseWordWithoutPunctuation() {
        let words = w("we need to split the work and then we start")
        XCTAssertEqual(PhraseCutter.cut(words: words, alreadySpoken: 0, stableCount: words.count), 6)  // before "and"
        XCTAssertEqual(PhraseCutter.cut(words: words, alreadySpoken: 6, stableCount: words.count), 10)   // "and then we start": 4 new words
    }

    func testFallbackCutsAtStableEndAfterFourWords() {
        XCTAssertEqual(PhraseCutter.cut(words: w("the backend team handles it"), alreadySpoken: 0, stableCount: 4), 4)
        XCTAssertNil(PhraseCutter.cut(words: w("the backend team"), alreadySpoken: 0, stableCount: 3))
        XCTAssertEqual(PhraseCutter.cut(words: w("a b c d e f"), alreadySpoken: 0, stableCount: 6, fallbackWords: 6), 6)
        XCTAssertNil(PhraseCutter.cut(words: w("a b c d e"), alreadySpoken: 0, stableCount: 5, fallbackWords: 6))
    }

    func testSentenceEndMayBeShort() {
        XCTAssertEqual(PhraseCutter.cut(words: w("Thanks."), alreadySpoken: 0, stableCount: 1), 1)
        XCTAssertEqual(PhraseCutter.cut(words: w("First part, then the second part. And"), alreadySpoken: 3, stableCount: 7), 6)
    }

    func testStableCountFollowsUnchangedPrefix() {
        XCTAssertEqual(PhraseCutter.stableCount(previous: w("so what I"), current: w("so what I wanted to")), 4)     // newest word still trusted-ish
        XCTAssertEqual(PhraseCutter.stableCount(previous: w("so what a"), current: w("so what I wanted to")), 4)
        XCTAssertEqual(PhraseCutter.stableCount(previous: [], current: w("hello")), 0)
    }

    func testVolumeIsClampedAndDefaultsToFull() {
        let d = UserDefaults.standard
        let old = d.object(forKey: SpeechQueue.volumeKey)
        defer { if let old { d.set(old, forKey: SpeechQueue.volumeKey) } else { d.removeObject(forKey: SpeechQueue.volumeKey) } }
        d.removeObject(forKey: SpeechQueue.volumeKey)
        XCTAssertEqual(SpeechQueue.volume, 1)
        d.set(0.4, forKey: SpeechQueue.volumeKey)
        XCTAssertEqual(SpeechQueue.volume, 0.4, accuracy: 0.001)
        d.set(3.0, forKey: SpeechQueue.volumeKey)
        XCTAssertEqual(SpeechQueue.volume, 1)
    }
}
