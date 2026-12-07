import Foundation

/// Live transcription over OpenAI's Realtime transcription WebSocket: text streams in while people speak and a
/// sentence is finalized after a short pause (server-side voice activity detection).
final class OpenAIRealtimeEngine: TranscriptionEngine, @unchecked Sendable {
    private let language: String?
    private let model: String
    private var task: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private let lock = NSLock()
    private var spans: [String: (start: Double, end: Double)] = [:]   // item id -> audio span (s), set when the item is committed
    private var speechActive = false
    private var boundary = 0.0              // audio position where the currently open item began
    private var stoppedAt: Double?          // server-reported end of the last speech
    private var commitPending = false
    private var prevForced = false          // the previous item was cut by our own commit
    private var slivers: Set<String> = []   // items that are just the leftover after a forced cut
    /// gpt-4o-transcribe only returns text once an item is committed, so while someone keeps talking we commit
    /// every `forcedCommitSeconds` instead of waiting for a pause (text then arrives ~0.5 s after each commit).
    /// The cut waits for a tiny dip in volume (between words) once `minItemSeconds` have passed, and is forced at `maxItemSeconds`.
    static let minItemSeconds = 1.3
    static let maxItemSeconds = 3.2
    private var quietRun = 0.0               // seconds of consecutive low-volume audio
    private var partials: [String: String] = [:]
    private var lastSent = 0.0
    private var sentSamples = 0
    private var closed = false

    init(language: String?, model: String = TranscriptionEngineID.openAIModel) {
        self.language = language
        self.model = model
    }

    func start(onPartial: @escaping @Sendable (String, String) -> Void,
               onSegment: @escaping @Sendable (TranscribedSegment) -> Void,
               onError: @escaping @Sendable (Error) -> Void) async throws {
        guard let key = APIKeyStore.readKey() else { throw LLMError.noKey }
        var req = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let ws = URLSession.shared.webSocketTask(with: req)
        task = ws
        ws.resume()

        try await send(Self.sessionUpdate(model: model, language: language))

        receiver = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    let msg = try await ws.receive()
                    guard case .string(let text) = msg, let d = text.data(using: .utf8),
                          let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                          let type = j["type"] as? String else { continue }
                    self.handle(type: type, json: j, onPartial: onPartial, onSegment: onSegment, onError: onError)
                } catch {
                    if !self.isClosed { onError(LLMError.network(error.localizedDescription)) }
                    return
                }
            }
        }
    }

    private func openSpeech() -> Bool { lock.lock(); defer { lock.unlock() }; return speechActive && lastSent - boundary > 0.2 }

    private func markClosed() { lock.lock(); closed = true; lock.unlock() }

    /// GA Realtime transcription session config (the beta shape is no longer accepted).
    static func sessionUpdate(model: String, language: String?) -> [String: Any] {
        var transcription: [String: Any] = ["model": model]
        if let language, !language.isEmpty { transcription["language"] = language }
        return ["type": "session.update", "session": [
            "type": "transcription",
            "audio": ["input": [
                "format": ["type": "audio/pcm", "rate": 24000],
                "transcription": transcription,
                "turn_detection": ["type": "server_vad", "threshold": 0.5, "prefix_padding_ms": 200, "silence_duration_ms": 350],
            ] as [String: Any]],
        ] as [String: Any]]
    }

    private var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    private func handle(type: String, json j: [String: Any],
                        onPartial: @Sendable (String, String) -> Void,
                        onSegment: @Sendable (TranscribedSegment) -> Void,
                        onError: @Sendable (Error) -> Void) {
        let id = j["item_id"] as? String ?? ""
        switch type {
        case "input_audio_buffer.speech_started":
            lock.lock(); speechActive = true; boundary = (j["audio_start_ms"] as? Double ?? lastSent * 1000) / 1000; lock.unlock()
        case "input_audio_buffer.speech_stopped":
            lock.lock(); speechActive = false; stoppedAt = (j["audio_end_ms"] as? Double ?? lastSent * 1000) / 1000; lock.unlock()
        case "input_audio_buffer.committed":
            lock.lock()
            let end = max(stoppedAt ?? lastSent, boundary)
            spans[id] = (boundary, end)
            if !commitPending, prevForced, end - boundary < 0.5 { slivers.insert(id) }
            prevForced = commitPending
            boundary = end
            stoppedAt = nil
            commitPending = false
            lock.unlock()
        case "conversation.item.input_audio_transcription.delta":
            guard let delta = j["delta"] as? String else { return }
            lock.lock()
            let t = (partials[id] ?? "") + delta
            partials[id] = t
            lock.unlock()
            onPartial(id, t.trimmingCharacters(in: .whitespacesAndNewlines))
        case "conversation.item.input_audio_transcription.completed":
            let text = (j["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            let span = spans.removeValue(forKey: id) ?? (lastSent, lastSent)
            let sliver = slivers.remove(id) != nil
            partials.removeValue(forKey: id)
            lock.unlock()
            onPartial(id, "")
            // a sliver of audio left over by a forced commit makes the model invent a word; drop those
            if sliver, text.count < 14 { return }
            if !text.isEmpty { onSegment(TranscribedSegment(start: span.start, end: span.end, text: text)) }
        case "error":
            if isClosed { return }                       // e.g. commit of an empty buffer while stopping
            if (((j["error"] as? [String: Any])?["message"] as? String) ?? "").contains("buffer too small") { return }   // our commit raced the server's own
            let m = ((j["error"] as? [String: Any])?["message"] as? String) ?? "realtime error"
            onError(LLMError.provider(m.replacingOccurrences(of: #"sk-[A-Za-z0-9_*\-]+"#, with: "sk-[redacted]", options: .regularExpression)))
        default: break
        }
    }

    func feed(_ samples: [Float]) {
        guard let task, !samples.isEmpty else { return }
        let pcm = Self.pcm16At24k(from: samples)
        lock.lock(); sentSamples += samples.count; lastSent = Double(sentSamples) / AudioChunker.sampleRate; lock.unlock()
        let json = "{\"type\":\"input_audio_buffer.append\",\"audio\":\"\(pcm.base64EncodedString())\"}"
        task.send(.string(json)) { _ in }
        lock.lock()
        let dur = Double(samples.count) / AudioChunker.sampleRate
        quietRun = AudioChunker.rms(samples) < 0.012 ? quietRun + dur : 0
        let open = lastSent - boundary
        let force = speechActive && !commitPending
            && ((open >= Self.minItemSeconds && quietRun >= 0.08) || open >= Self.maxItemSeconds)
        if force { commitPending = true }
        lock.unlock()
        if force { task.send(.string("{\"type\":\"input_audio_buffer.commit\"}")) { _ in } }
    }

    func finish() async {
        // force the last sentence out (if one is open), give the server a moment to answer, then close
        if openSpeech() { try? await send(["type": "input_audio_buffer.commit"]) }
        markClosed()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        task?.cancel(with: .normalClosure, reason: nil)
        receiver?.cancel()
        task = nil
        receiver = nil
    }

    private func send(_ obj: [String: Any]) async throws {
        let d = try JSONSerialization.data(withJSONObject: obj)
        try await task?.send(.string(String(decoding: d, as: UTF8.self)))
    }

    /// 16 kHz Float -> 24 kHz little-endian Int16 (linear interpolation), the Realtime API's PCM format.
    static func pcm16At24k(from x: [Float]) -> Data {
        let n = x.count * 3 / 2
        var out = Data(capacity: n * 2)
        for i in 0..<n {
            let pos = Float(i) * (2.0 / 3.0)
            let a = Int(pos), f = pos - Float(a)
            let v = a + 1 < x.count ? x[a] * (1 - f) + x[a + 1] * f : x[min(a, x.count - 1)]
            let s = Int16(max(-1, min(1, v)) * Float(Int16.max))
            withUnsafeBytes(of: s.littleEndian) { out.append(contentsOf: $0) }
        }
        return out
    }
}
