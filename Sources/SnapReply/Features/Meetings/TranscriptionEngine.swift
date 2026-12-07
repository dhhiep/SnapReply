import Foundation

/// One finished stretch of recognized speech; times are seconds from the start of the recording.
struct TranscribedSegment: Sendable {
    var start: Double
    var end: Double
    var text: String
}

enum TranscriptionEngineID: String, CaseIterable {
    case openai          // Realtime WebSocket: live words, sentence finalized at a pause
    case openaiBatch     // pause-cut chunks over REST (slower, simpler)
    case apple

    static let key = "sttEngine"
    static let modelKey = "sttOpenAIModel"
    static let defaultModel = "gpt-4o-transcribe"

    static var current: TranscriptionEngineID {
        TranscriptionEngineID(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .openai
    }
    static var openAIModel: String {
        let m = UserDefaults.standard.string(forKey: modelKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return m.isEmpty ? defaultModel : m
    }

    var title: String {
        switch self {
        case .openai: return tr("OpenAI Realtime (live, đám mây)", "OpenAI Realtime (live, cloud)")
        case .openaiBatch: return tr("OpenAI theo đoạn (chậm hơn)", "OpenAI in chunks (slower)")
        case .apple: return tr("Apple trên máy (macOS 26)", "Apple on-device (macOS 26)")
        }
    }

    static var appleAvailable: Bool { if #available(macOS 26, *) { return true } else { return false } }
}

/// Turns the live audio stream into text segments.
protocol TranscriptionEngine: AnyObject {
    /// `onPartial(id, text)` carries the sentence being spoken right now (replaces the previous text for that id);
    /// `onSegment` delivers it finalized. Callbacks may come from any thread.
    func start(onPartial: @escaping @Sendable (String, String) -> Void,
               onSegment: @escaping @Sendable (TranscribedSegment) -> Void,
               onError: @escaping @Sendable (Error) -> Void) async throws
    /// Mono 16 kHz Float samples. Called from the capture queue.
    func feed(_ samples: [Float])
    /// Flushes pending audio and waits until every segment was delivered.
    func finish() async
}

/// Chunks audio at pauses and sends each chunk to OpenAI's transcription endpoint, strictly in order.
final class OpenAITranscriptionEngine: TranscriptionEngine, @unchecked Sendable {
    private let language: String?          // ISO-639-1 hint, nil = auto-detect
    private let transcriber: OpenAITranscriber
    private let lock = NSLock()
    private var chunker = AudioChunker()
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var worker: Task<Void, Never>?

    init(language: String?, transcriber: OpenAITranscriber = OpenAITranscriber()) {
        self.language = language
        self.transcriber = transcriber
    }

    func start(onPartial: @escaping @Sendable (String, String) -> Void,
               onSegment: @escaping @Sendable (TranscribedSegment) -> Void,
               onError: @escaping @Sendable (Error) -> Void) async throws {
        guard APIKeyStore.readKey() != nil else { throw LLMError.noKey }
        let (stream, cont) = AsyncStream<AudioChunk>.makeStream()
        continuation = cont
        let lang = language, tr = transcriber
        worker = Task {
            var tail = ""    // end of the previous text keeps names and terms consistent across chunks
            for await chunk in stream {
                do {
                    let text = try await tr.transcribe(samples: chunk.samples, language: lang, prompt: tail)
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { continue }
                    tail = String(clean.suffix(200))
                    onSegment(TranscribedSegment(start: chunk.startSeconds, end: chunk.startSeconds + chunk.duration, text: clean))
                } catch {
                    onError(error)
                }
            }
        }
    }

    func feed(_ samples: [Float]) {
        lock.lock()
        let chunks = chunker.feed(samples)
        lock.unlock()
        for c in chunks { continuation?.yield(c) }
    }

    private func flushChunker() -> AudioChunk? {
        lock.lock(); defer { lock.unlock() }
        return chunker.flush()
    }

    func finish() async {
        let last = flushChunker()
        if let last { continuation?.yield(last) }
        continuation?.finish()
        await worker?.value
        continuation = nil
        worker = nil
    }
}

/// POST /v1/audio/transcriptions (multipart WAV upload) with the same transient-failure retries as the chat client.
struct OpenAITranscriber {
    var model: String = TranscriptionEngineID.openAIModel
    var session: URLSession = .shared
    var retryDelays: [Double] = [0.8, 2.0]
    private let url = URL(string: "https://api.openai.com/v1/audio/transcriptions")!

    func transcribe(samples: [Float], language: String?, prompt: String) async throws -> String {
        guard let key = APIKeyStore.readKey() else { throw LLMError.noKey }
        let req = Self.makeRequest(url: url, key: key, model: model, wav: WAVEncoder.data(samples: samples),
                                   language: language, prompt: prompt)
        var attempt = 0
        while true {
            do {
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                if OpenAIClient.transientStatuses.contains(code), attempt < retryDelays.count {
                    try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
                    attempt += 1
                    continue
                }
                guard code == 200 else { throw LLMError.from(status: code, body: data) }
                return try Self.parse(data)
            } catch let e as URLError where OpenAIClient.isTransient(e) && attempt < retryDelays.count {
                try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
                attempt += 1
            } catch let e as LLMError {
                throw e
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw LLMError.network(error.localizedDescription)
            }
        }
    }

    static func parse(_ data: Data) throws -> String {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let t = j["text"] as? String else {
            throw LLMError.badOutput
        }
        return t
    }

    static func makeRequest(url: URL, key: String, model: String, wav: Data, language: String?, prompt: String) -> URLRequest {
        let boundary = "snapreply-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        field("response_format", "json")
        if let language, !language.isEmpty { field("language", language) }
        if !prompt.isEmpty { field("prompt", prompt) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"chunk.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        req.timeoutInterval = 60
        return req
    }

    /// OpenAI wants ISO-639-1 ("zh", not "zh-Hans").
    static func isoCode(for code: String) -> String { code.split(separator: "-").first.map(String.init) ?? code }
}
