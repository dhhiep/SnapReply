import Foundation

enum LLMError: LocalizedError {
    case noKey
    case http(Int, String)
    case badOutput
    case network(String)
    case provider(String)     // a CLI backend failed; message is already readable

    var errorDescription: String? {
        switch self {
        case .noKey: return tr("Chưa có API key. Mở Cài đặt để nhập.", "No API key yet. Open Settings to add one.")
        case .http(401, _): return tr("API key không hợp lệ (401). Kiểm tra lại trong Cài đặt.", "Invalid API key (401). Check it in Settings.")
        case .http(429, _): return tr("Bị giới hạn hoặc hết hạn mức (429). Thử lại sau.", "Rate limited or out of quota (429). Try again later.")
        case .http(let code, let msg): return tr("Lỗi OpenAI (\(code)): \(msg)", "OpenAI error (\(code)): \(msg)")
        case .badOutput: return tr("AI trả kết quả không đúng định dạng. Thử lại.", "The AI returned an unexpected format. Try again.")
        case .network(let m): return tr("Lỗi mạng: \(m)", "Network error: \(m)")
        case .provider(let m): return m
        }
    }

    static func from(status: Int, body: Data) -> LLMError {
        var message = ""
        if let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let e = j["error"] as? [String: Any], let m = e["message"] as? String { message = m }
        // never surface key fragments
        message = message.replacingOccurrences(of: #"sk-[A-Za-z0-9_*\-]+"#, with: "sk-[redacted]", options: .regularExpression)
        return .http(status, String(message.prefix(200)))
    }
}

/// OpenAI Responses API client: streaming translate + structured-output draft.
struct OpenAIClient {
    var model: String = AppSettings.model
    var session: URLSession = .shared                 // tests inject a mock session
    var retryDelays: [Double] = [0.8, 2.0]            // waits before retry 1 and 2 (transient failures only)
    private let base = URL(string: "https://api.openai.com/v1")!

    /// HTTP statuses worth retrying (rate limit / overloaded / gateway hiccups).
    static let transientStatuses: Set<Int> = [429, 500, 502, 503, 504]

    // MARK: Translate (streaming text)

    func translateStream(jpegs: [Data], ocrText: String, extraContext: String? = nil, mode: ExplainMode = AppSettings.explainMode) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    var content: [[String: Any]] = []
                    if !jpegs.isEmpty {
                        content.append(["type": "input_text", "text": jpegs.count == 1
                            ? "Here is the screenshot."
                            : "Here are \(jpegs.count) consecutive tiles (top to bottom, slightly overlapping) of one long screenshot."])
                        for j in jpegs { content.append(["type": "input_image", "image_url": "data:image/jpeg;base64,\(j.base64EncodedString())"]) }
                    } else {
                        content.append(["type": "input_text", "text": "OCR text of the screenshot:\n\(ocrText)"])
                    }
                    if let extra = extraContext, !extra.isEmpty {
                        content.append(["type": "input_text", "text":
                            "Extra context from the user (use it to interpret and translate correctly):\n\(extra)"])
                    }
                    let body: [String: Any] = [
                        "model": model,
                        "instructions": PromptLibrary.translateSystem(mode: mode),
                        "input": [["role": "user", "content": content]],
                        "stream": true,
                    ]
                    let req = try makeRequest(path: "responses", body: body)
                    var attempt = 0
                    var connected: (URLSession.AsyncBytes, HTTPURLResponse)?
                    while connected == nil {
                        do {
                            let (b, resp) = try await session.bytes(for: req)
                            guard let h = resp as? HTTPURLResponse else { throw LLMError.badOutput }
                            if h.statusCode == 200 { connected = (b, h); break }
                            var data = Data()
                            for try await x in b { data.append(x); if data.count > 4000 { break } }
                            if Self.transientStatuses.contains(h.statusCode), attempt < retryDelays.count {
                                try await Task.sleep(nanoseconds: UInt64(Self.waitSeconds(h, default: retryDelays[attempt]) * 1e9))
                                attempt += 1
                                continue
                            }
                            throw LLMError.from(status: h.statusCode, body: data)
                        } catch let e as URLError where Self.isTransient(e) && attempt < retryDelays.count {
                            try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
                            attempt += 1
                        }
                    }
                    guard let (bytes, _) = connected else { throw LLMError.badOutput }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data: ") else { continue }
                        let payload = String(line.dropFirst(6))
                        if payload == "[DONE]" { break }
                        guard let d = payload.data(using: .utf8),
                              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                              let type = j["type"] as? String else { continue }
                        switch type {
                        case "response.output_text.delta":
                            if let delta = j["delta"] as? String { cont.yield(delta) }
                        case "response.completed":
                            UsageTracker.shared.recordOpenAI(usage: (j["response"] as? [String: Any])?["usage"] as? [String: Any])
                        case "response.failed", "error":
                            throw LLMError.badOutput
                        default: break
                        }
                    }
                    cont.finish()
                } catch let e as LLMError {
                    cont.finish(throwing: e)
                } catch is CancellationError {
                    cont.finish()
                } catch {
                    cont.finish(throwing: LLMError.network(error.localizedDescription))
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Draft (structured JSON, short output)

    func draft(ocrText: String, jpegs: [Data], idea: String, context: String? = nil) async throws -> [ReplyOption] {
        var content: [[String: Any]] = []
        var text = ""
        if let context { text += "Earlier in this conversation (oldest first):\n\(context)\n\n" }
        text += "My idea or instruction (any language, usually \(OutputLanguage.explain.english); it may be as short as \"reply for me\"): \(idea)\n"
        if ocrText.isEmpty, !jpegs.isEmpty {
            text += "The conversation is in the attached screenshot(s) (consecutive tiles, top to bottom, may overlap). Reply to the latest message from the other person."
            content.append(["type": "input_text", "text": text])
            for j in jpegs { content.append(["type": "input_image", "image_url": "data:image/jpeg;base64,\(j.base64EncodedString())"]) }
        } else {
            text += "Latest message(s) from the other person (OCR text) that I am replying to:\n\(ocrText)"
            content.append(["type": "input_text", "text": text])
        }
        let body: [String: Any] = [
            "model": model,
            "instructions": PromptLibrary.draftSystem(),
            "input": [["role": "user", "content": content]],
            "text": ["format": ["type": "json_schema", "name": "reply", "strict": true, "schema": PromptLibrary.draftSchema]],
        ]
        let req = try makeRequest(path: "responses", body: body)
        let (data, resp) = try await send(req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw LLMError.from(status: (resp as? HTTPURLResponse)?.statusCode ?? -1, body: data)
        }
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let out = j["output"] as? [[String: Any]] else { throw LLMError.badOutput }
        for item in out {
            for c in (item["content"] as? [[String: Any]]) ?? [] where c["type"] as? String == "output_text" {
                if let t = c["text"] as? String, let d = t.data(using: .utf8) {
                    struct Result: Decodable { var options: [Opt] }
                    struct Opt: Decodable { var text_en: String; var back_translation_vi: String }
                    if let r = try? JSONDecoder().decode(Result.self, from: d), !r.options.isEmpty {
                        return r.options.map { ReplyOption(textEn: $0.text_en, backTranslationVi: $0.back_translation_vi) }
                    }
                }
            }
        }
        throw LLMError.badOutput
    }

    // MARK: Connection test

    /// Validates the key and that the model is accessible.
    func ping() async throws {
        guard let key = APIKeyStore.readKey() else { throw LLMError.noKey }
        var req = URLRequest(url: base.appendingPathComponent("models/\(model)"))
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 20
        let (data, resp) = try await send(req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        if code != 200 { throw LLMError.from(status: code, body: data) }
    }

    // MARK: Plain text completion (thread chat)

    func complete(instructions: String, input: String) async throws -> String {
        let body: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": [["role": "user", "content": [["type": "input_text", "text": input]]]],
        ]
        let req = try makeRequest(path: "responses", body: body)
        var r = req
        r.timeoutInterval = 120
        let (data, resp) = try await send(r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200 else { throw LLMError.from(status: code, body: data) }
        guard let t = Self.outputText(from: data), !t.isEmpty else { throw LLMError.badOutput }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Generic structured output (text only)

    func structured(instructions: String, input: String, name: String, schema: [String: Any]) async throws -> [String: Any] {
        let body: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": [["role": "user", "content": [["type": "input_text", "text": input]]]],
            "text": ["format": ["type": "json_schema", "name": name, "strict": true, "schema": schema]],
        ]
        let req = try makeRequest(path: "responses", body: body)
        let (data, resp) = try await send(req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200 else { throw LLMError.from(status: code, body: data) }
        guard let t = Self.outputText(from: data), let d = t.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw LLMError.badOutput }
        return obj
    }

    // MARK: Thread title

    /// Very short title for a conversation, from its first gist/text.
    func generateTitle(from text: String) async throws -> String {
        let body: [String: Any] = [
            "model": model,
            "instructions": PromptLibrary.titleSystem,
            "input": [["role": "user", "content": [["type": "input_text", "text": String(text.prefix(1500))]]]],
        ]
        let req = try makeRequest(path: "responses", body: body)
        let (data, resp) = try await send(req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200 else { throw LLMError.from(status: code, body: data) }
        guard let t = Self.outputText(from: data) else { throw LLMError.badOutput }
        let cleaned = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ \n.")).replacingOccurrences(of: "\n", with: " ")
        guard !cleaned.isEmpty else { throw LLMError.badOutput }
        return String(cleaned.prefix(60))
    }

    /// First `output_text` of a Responses API payload.
    static func outputText(from data: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let out = j["output"] as? [[String: Any]] else { return nil }
        for item in out {
            for c in (item["content"] as? [[String: Any]]) ?? [] where c["type"] as? String == "output_text" {
                if let t = c["text"] as? String { return t }
            }
        }
        return nil
    }

    // MARK: Model list

    /// Chat-capable model ids available to this key (filtered, sorted).
    func listModels() async throws -> [String] {
        guard let key = APIKeyStore.readKey() else { throw LLMError.noKey }
        var req = URLRequest(url: base.appendingPathComponent("models"))
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 20
        let (data, resp) = try await send(req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200 else { throw LLMError.from(status: code, body: data) }
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = j["data"] as? [[String: Any]] else { throw LLMError.badOutput }
        return ModelCatalog.chatModels(from: list.compactMap { $0["id"] as? String })
    }

    // MARK: Helpers

    private func makeRequest(path: String, body: [String: Any]) throws -> URLRequest {
        guard let key = APIKeyStore.readKey() else { throw LLMError.noKey }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 60
        return req
    }

    /// One request with up to `retryDelays.count` retries on transient HTTP statuses or dropped connections.
    private func send(_ req: URLRequest) async throws -> (Data, URLResponse) {
        var attempt = 0
        while true {
            do {
                let (data, resp) = try await session.data(for: req)
                if let h = resp as? HTTPURLResponse, Self.transientStatuses.contains(h.statusCode), attempt < retryDelays.count {
                    try await Task.sleep(nanoseconds: UInt64(Self.waitSeconds(h, default: retryDelays[attempt]) * 1e9))
                    attempt += 1
                    continue
                }
                if (resp as? HTTPURLResponse)?.statusCode == 200 { UsageTracker.shared.recordOpenAI(responseData: data) }
                return (data, resp)
            } catch let e as URLError where Self.isTransient(e) && attempt < retryDelays.count {
                try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
                attempt += 1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw LLMError.network(error.localizedDescription)
            }
        }
    }

    static func isTransient(_ e: URLError) -> Bool {
        [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed]
            .contains(e.code)
    }

    /// Honours a short `Retry-After` header, otherwise uses the default backoff.
    static func waitSeconds(_ h: HTTPURLResponse, default d: Double) -> Double {
        if let v = h.value(forHTTPHeaderField: "Retry-After"), let secs = Double(v), secs > 0, secs <= 5 { return secs }
        return d
    }
}

/// Picks the models worth showing in the Settings dropdown from the raw `/v1/models` ids.
enum ModelCatalog {
    static let fallback = ["gpt-4.1-mini", "gpt-4.1", "gpt-4o-mini", "gpt-4o"]

    private static let prefixes = ["gpt-", "chatgpt-", "o1", "o3", "o4"]
    private static let excluded = [
        "audio", "realtime", "transcribe", "tts", "image", "embedding", "moderation",
        "search", "instruct", "whisper", "dall", "codex", "computer-use", "davinci", "babbage", "preview-",
    ]

    static func chatModels(from ids: [String]) -> [String] {
        let candidates = ids.filter { id in
            prefixes.contains { id.hasPrefix($0) } && !excluded.contains { id.contains($0) }
        }
        let set = Set(candidates)
        // hide dated snapshots (gpt-4.1-2025-04-14) when the plain alias is also available
        let cleaned = candidates.filter { id in
            guard let r = id.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) else { return true }
            return !set.contains(String(id[..<r.lowerBound]))
        }
        return cleaned.sorted()
    }
}

// MARK: Streaming plain text (live translation: first words show up in ~0.3 s)

extension OpenAIClient {
    /// `finishOnTextDone`: end the stream when the text is complete instead of waiting for the final `response.completed`
    /// event, which arrives about a second later (measured). Token usage of such calls is not recorded.
    func streamText(instructions: String, input: String, finishOnTextDone: Bool = true) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let body: [String: Any] = [
                        "model": model,
                        "instructions": instructions,
                        "input": [["role": "user", "content": [["type": "input_text", "text": input]]]],
                        "stream": true,
                    ]
                    var req = try makeRequest(path: "responses", body: body)
                    req.timeoutInterval = 30
                    var attempt = 0
                    var connected: URLSession.AsyncBytes?
                    while connected == nil {
                        do {
                            let (b, resp) = try await session.bytes(for: req)
                            guard let h = resp as? HTTPURLResponse else { throw LLMError.badOutput }
                            if h.statusCode == 200 { connected = b; break }
                            var data = Data()
                            for try await x in b { data.append(x); if data.count > 4000 { break } }
                            if Self.transientStatuses.contains(h.statusCode), attempt < retryDelays.count {
                                try await Task.sleep(nanoseconds: UInt64(Self.waitSeconds(h, default: retryDelays[attempt]) * 1e9))
                                attempt += 1
                                continue
                            }
                            throw LLMError.from(status: h.statusCode, body: data)
                        } catch let e as URLError where Self.isTransient(e) && attempt < retryDelays.count {
                            try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt] * 1e9))
                            attempt += 1
                        }
                    }
                    guard let bytes = connected else { throw LLMError.badOutput }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data: ") else { continue }
                        let payload = String(line.dropFirst(6))
                        if payload == "[DONE]" { break }
                        guard let d = payload.data(using: .utf8),
                              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                              let type = j["type"] as? String else { continue }
                        if type == "response.output_text.delta", let delta = j["delta"] as? String { cont.yield(delta) }
                        else if type == "response.output_text.done", finishOnTextDone { break }
                        else if type == "response.completed" {
                            UsageTracker.shared.recordOpenAI(usage: (j["response"] as? [String: Any])?["usage"] as? [String: Any])
                        } else if type == "response.failed" || type == "error" { throw LLMError.badOutput }
                    }
                    cont.finish()
                } catch let e as LLMError { cont.finish(throwing: e) }
                catch is CancellationError { cont.finish() }
                catch { cont.finish(throwing: LLMError.network(error.localizedDescription)) }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
