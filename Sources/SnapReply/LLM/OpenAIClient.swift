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
    private let base = URL(string: "https://api.openai.com/v1")!

    // MARK: Translate (streaming text)

    func translateStream(jpegs: [Data], ocrText: String, extraContext: String? = nil) -> AsyncThrowingStream<String, Error> {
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
                        "instructions": PromptLibrary.translateSystem(mode: AppSettings.explainMode),
                        "input": [["role": "user", "content": content]],
                        "stream": true,
                    ]
                    let req = try makeRequest(path: "responses", body: body)
                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse else { throw LLMError.badOutput }
                    if http.statusCode != 200 {
                        var data = Data()
                        for try await b in bytes { data.append(b); if data.count > 4000 { break } }
                        throw LLMError.from(status: http.statusCode, body: data)
                    }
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
        text += "User idea (Vietnamese): \(idea)\n"
        if ocrText.isEmpty, !jpegs.isEmpty {
            text += "The conversation is in the attached screenshot(s) (consecutive tiles, top to bottom, may overlap)."
            content.append(["type": "input_text", "text": text])
            for j in jpegs { content.append(["type": "input_image", "image_url": "data:image/jpeg;base64,\(j.base64EncodedString())"]) }
        } else {
            text += "Latest message(s), OCR text:\n\(ocrText)"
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

    private func send(_ req: URLRequest) async throws -> (Data, URLResponse) {
        do { return try await URLSession.shared.data(for: req) }
        catch { throw LLMError.network(error.localizedDescription) }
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
