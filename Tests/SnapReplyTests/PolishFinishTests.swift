import XCTest
@testable import SnapReply

// MARK: - Mock network

final class MockURLProtocol: URLProtocol {
    static let lock = NSLock()
    nonisolated(unsafe) static var responder: ((Int, URLRequest) -> (Int, [String: String], Data))?
    nonisolated(unsafe) static var requestCount = 0

    static func reset(_ r: @escaping (Int, URLRequest) -> (Int, [String: String], Data)) {
        lock.lock(); responder = r; requestCount = 0; lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.requestCount += 1
        let n = Self.requestCount
        let r = Self.responder
        Self.lock.unlock()
        let (status, headers, body) = r?(n, request) ?? (500, [:], Data())
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class RetryTests: XCTestCase {
    private func client() -> OpenAIClient {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        var c = OpenAIClient(model: "test-model")
        c.session = URLSession(configuration: cfg)
        c.retryDelays = [0.01, 0.01]
        return c
    }

    private let okBody = #"{"output":[{"content":[{"type":"output_text","text":"hello"}]}],"usage":{"input_tokens":120,"output_tokens":30}}"#

    override func setUp() { APIKeyStore.saveKey("test-key-not-real") }
    override func tearDown() { APIKeyStore.deleteKey() }

    func testRetriesTransientStatusesThenSucceeds() async throws {
        let ok = okBody
        MockURLProtocol.reset { n, _ in n < 3 ? (503, [:], Data("{}".utf8)) : (200, [:], Data(ok.utf8)) }
        let text = try await client().complete(instructions: "x", input: "y")
        XCTAssertEqual(text, "hello")
        XCTAssertEqual(MockURLProtocol.requestCount, 3)
    }

    func testGivesUpAfterTwoRetries() async {
        MockURLProtocol.reset { _, _ in (429, [:], Data(#"{"error":{"message":"slow down"}}"#.utf8)) }
        do {
            _ = try await client().complete(instructions: "x", input: "y")
            XCTFail("expected an error")
        } catch let LLMError.http(code, _) {
            XCTAssertEqual(code, 429)
            XCTAssertEqual(MockURLProtocol.requestCount, 3)     // 1 try + 2 retries
        } catch { XCTFail("wrong error \(error)") }
    }

    func testDoesNotRetryClientErrors() async {
        MockURLProtocol.reset { _, _ in (401, [:], Data(#"{"error":{"message":"bad key"}}"#.utf8)) }
        do {
            _ = try await client().complete(instructions: "x", input: "y")
            XCTFail("expected an error")
        } catch let LLMError.http(code, _) {
            XCTAssertEqual(code, 401)
            XCTAssertEqual(MockURLProtocol.requestCount, 1)
        } catch { XCTFail("wrong error \(error)") }
    }

    func testStreamingRetriesBeforeFirstByte() async throws {
        let sse = """
        data: {"type":"response.output_text.delta","delta":"Xin "}

        data: {"type":"response.output_text.delta","delta":"chào"}

        data: {"type":"response.completed","response":{"usage":{"input_tokens":50,"output_tokens":7}}}

        """
        MockURLProtocol.reset { n, _ in n == 1 ? (502, [:], Data()) : (200, ["Content-Type": "text/event-stream"], Data(sse.utf8)) }
        var got = ""
        for try await d in client().translateStream(jpegs: [], ocrText: "hi") { got += d }
        XCTAssertEqual(got, "Xin chào")
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
    }

    func testRetryAfterHeaderIsHonouredOnlyWhenShort() {
        func resp(_ v: String) -> HTTPURLResponse {
            HTTPURLResponse(url: URL(string: "https://x")!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": v])!
        }
        XCTAssertEqual(OpenAIClient.waitSeconds(resp("2"), default: 0.8), 2)
        XCTAssertEqual(OpenAIClient.waitSeconds(resp("120"), default: 0.8), 0.8)
        XCTAssertEqual(OpenAIClient.waitSeconds(resp("soon"), default: 0.8), 0.8)
    }

    func testSuccessfulCallsAreCountedInUsage() async throws {
        let ok = okBody
        MockURLProtocol.reset { _, _ in (200, [:], Data(ok.utf8)) }
        let before = UsageTracker.shared.totals(for: .openai)
        _ = try await client().complete(instructions: "x", input: "y")
        let after = UsageTracker.shared.totals(for: .openai)
        XCTAssertEqual(after.calls, before.calls + 1)
        XCTAssertEqual(after.inputTokens, before.inputTokens + 120)
        XCTAssertEqual(after.outputTokens, before.outputTokens + 30)
    }
}

// MARK: - Usage tracker

final class UsageTrackerTests: XCTestCase {
    private func tracker(at date: @escaping () -> Date) -> UsageTracker {
        let suite = "snapreply-usage-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return UsageTracker(defaults: d, now: date)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int = 15) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testAccumulatesPerProviderAndMonth() {
        var now = date(2026, 12)
        let t = tracker { now }
        t.record(.openai, input: 100, output: 20)
        t.record(.openai, input: 50, output: 5)
        t.record(.claude, input: 10, output: 2, costUSD: 0.01)
        XCTAssertEqual(t.totals(for: .openai), UsageTotals(calls: 2, inputTokens: 150, outputTokens: 25, costUSD: 0))
        XCTAssertEqual(t.totals(for: .claude).costUSD, 0.01, accuracy: 1e-9)
        XCTAssertEqual(t.totals(for: .codex).calls, 0)

        now = date(2027, 1, 2)                                  // new month starts from zero…
        XCTAssertEqual(t.totals(for: .openai).calls, 0)
        t.record(.openai, input: 1, output: 1)
        XCTAssertEqual(t.totals(for: .openai).calls, 1)
        XCTAssertEqual(t.totals(for: .openai, month: date(2026, 12)).calls, 2)   // …and December is still there
    }

    func testIgnoresNegativeNumbersAndResets() {
        let t = tracker { Date() }
        t.record(.openai, input: -5, output: -1, costUSD: -2)
        XCTAssertEqual(t.totals(for: .openai), UsageTotals(calls: 1, inputTokens: 0, outputTokens: 0, costUSD: 0))
        t.reset()
        XCTAssertEqual(t.totals(for: .openai).calls, 0)
    }

    func testKeepsOnlyTwelveMonths() {
        var now = date(2025, 1)
        let t = tracker { now }
        for m in 1...14 { now = date(2025 + (m - 1) / 12, ((m - 1) % 12) + 1); t.record(.openai) }
        XCTAssertEqual(t.totals(for: .openai, month: date(2025, 1)).calls, 0, "oldest months are pruned")
        XCTAssertEqual(t.totals(for: .openai, month: date(2026, 2)).calls, 1)
    }

    func testCompactFormatting() {
        XCTAssertEqual(UsageTracker.compact(999), "999")
        XCTAssertEqual(UsageTracker.compact(12_345), "12.3K")
        XCTAssertEqual(UsageTracker.compact(2_500_000), "2.50M")
    }
}

// MARK: - Reply style

final class ReplyStyleTests: XCTestCase {
    func testOptionCountAndStyleShapeThePrompt() {
        XCTAssertTrue(PromptLibrary.draftSystem(style: ReplyStyle(optionCount: 1)).contains("exactly 1 option"))
        XCTAssertTrue(PromptLibrary.draftSystem(style: ReplyStyle(optionCount: 2)).contains("exactly 2 options"))
        let three = PromptLibrary.draftSystem(style: ReplyStyle(optionCount: 3))
        XCTAssertTrue(three.contains("exactly 3 options") && three.contains("(3)"))

        let formal = PromptLibrary.draftSystem(style: ReplyStyle(optionCount: 2, length: .medium, tone: .formal, note: "Never use exclamation marks"))
        XCTAssertTrue(formal.contains("3-5 sentences"))
        XCTAssertTrue(formal.contains("formal and professional"))
        XCTAssertTrue(formal.contains("Never use exclamation marks"))

        let casual = PromptLibrary.draftSystem(style: ReplyStyle(tone: .casual))
        XCTAssertTrue(casual.contains("friendly and casual"))
        XCTAssertFalse(casual.contains("own notes"))
    }

    func testCurrentClampsAndFallsBack() {
        let d = UserDefaults.standard
        let saved = [ReplyStyle.optionCountKey, ReplyStyle.lengthKey, ReplyStyle.toneKey, ReplyStyle.noteKey].map { ($0, d.object(forKey: $0)) }
        defer { for (k, v) in saved { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } } }

        d.set(9, forKey: ReplyStyle.optionCountKey)
        d.set("bogus", forKey: ReplyStyle.lengthKey)
        d.set("formal", forKey: ReplyStyle.toneKey)
        d.set("  keep it brief  ", forKey: ReplyStyle.noteKey)
        let s = ReplyStyle.current
        XCTAssertEqual(s.optionCount, 3)
        XCTAssertEqual(s.length, .short)
        XCTAssertEqual(s.tone, .formal)
        XCTAssertEqual(s.note, "keep it brief")
        d.set(0, forKey: ReplyStyle.optionCountKey)
        XCTAssertEqual(ReplyStyle.current.optionCount, 1)
    }
}
