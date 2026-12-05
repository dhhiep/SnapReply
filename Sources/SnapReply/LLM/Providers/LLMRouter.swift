import Foundation

/// One entry point for thread chat and drafts, whichever provider/model the user picked.
enum LLMRouter {
    // MARK: Chat (plain text)

    static func chat(_ sel: ProviderSelection, system: String, prompt: String) async throws -> String {
        switch sel.provider {
        case .openai:
            return try await OpenAIClient(model: sel.model).complete(instructions: system, input: prompt)
        case .claude:
            return try await ClaudeCLI.run(system: system, prompt: prompt, model: sel.model).text
        case .codex:
            return try await CodexCLI.run(system: system, prompt: prompt, model: sel.model)
        }
    }

    // MARK: Draft (2 options, structured)

    static func draft(_ sel: ProviderSelection, ocrText: String, imageURL: URL?, idea: String, context: String?) async throws -> [ReplyOption] {
        let useImage = ocrText.isEmpty && imageURL != nil
        switch sel.provider {
        case .openai:
            let jpegs = useImage ? ImagePrep.jpegTiles(from: imageURL!) : []
            return try await OpenAIClient(model: sel.model).draft(ocrText: ocrText, jpegs: jpegs, idea: idea, context: context)

        case .claude:
            var prompt = PromptLibrary.draftUserText(idea: idea, context: context, ocrText: ocrText)
            var dirs: [URL] = []
            if useImage, let url = imageURL {
                prompt += "\nThe conversation is in the screenshot at \(url.path). Read it with the Read tool."
                dirs = [url.deletingLastPathComponent()]
            }
            let out = try await ClaudeCLI.run(system: PromptLibrary.draftSystem(), prompt: prompt, model: sel.model,
                                              imageDirs: dirs, schema: PromptLibrary.draftSchema)
            if let s = out.structured, let opts = parseOptions(s) { return opts }
            if let opts = parseOptions(jsonFrom: out.text) { return opts }
            throw LLMError.badOutput

        case .codex:
            let prompt = PromptLibrary.draftUserText(idea: idea, context: context, ocrText: ocrText)
                + "\n\nReturn ONLY JSON, no markdown: {\"options\":[{\"text_en\":\"...\",\"back_translation_vi\":\"...\"},{\"text_en\":\"...\",\"back_translation_vi\":\"...\"}]}"
            let text = try await CodexCLI.run(system: PromptLibrary.draftSystem(), prompt: prompt, model: sel.model,
                                              imagePaths: useImage ? [imageURL!.path] : [])
            if let opts = parseOptions(jsonFrom: text) { return opts }
            throw LLMError.badOutput
        }
    }

    // MARK: Structured text-only call (polish, rewrite)

    static func structured(_ sel: ProviderSelection, system: String, prompt: String, name: String,
                           schema: [String: Any], jsonHint: String) async throws -> [String: Any] {
        switch sel.provider {
        case .openai:
            return try await OpenAIClient(model: sel.model).structured(instructions: system, input: prompt, name: name, schema: schema)
        case .claude:
            let out = try await ClaudeCLI.run(system: system, prompt: prompt, model: sel.model, schema: schema)
            if let d = out.structured as? [String: Any] { return d }
            if let d = parseJSONObject(from: out.text) { return d }
            throw LLMError.badOutput
        case .codex:
            let text = try await CodexCLI.run(system: system, prompt: prompt + "\n\nReturn ONLY JSON, no markdown: " + jsonHint, model: sel.model)
            if let d = parseJSONObject(from: text) { return d }
            throw LLMError.badOutput
        }
    }

    struct PolishResult: Equatable {
        var polished: String
        var backTranslationVi: String
        var notes: [String]
    }

    static func polish(_ sel: ProviderSelection, text: String, context: String?) async throws -> PolishResult {
        var prompt = ""
        if let context { prompt += "Conversation context (oldest first):\n\(context)\n\n" }
        prompt += "Text to polish (written in \(OutputLanguage.reply.english)):\n\(text)"
        let d = try await structured(sel, system: PromptLibrary.polishSystem, prompt: prompt, name: "polish",
                                     schema: PromptLibrary.polishSchema,
                                     jsonHint: "{\"polished\":\"...\",\"back_translation_vi\":\"...\",\"notes_vi\":[\"...\"]}")
        guard let r = parsePolish(d) else { throw LLMError.badOutput }
        return r
    }

    static func rewrite(_ sel: ProviderSelection, current: String, instruction: String, context: String?) async throws -> ReplyOption {
        var prompt = ""
        if let context { prompt += "Conversation context (oldest first):\n\(context)\n\n" }
        prompt += "Current reply:\n\(current)\n\nInstruction: \(instruction)"
        let d = try await structured(sel, system: PromptLibrary.rewriteSystem, prompt: prompt, name: "rewrite",
                                     schema: PromptLibrary.rewriteSchema,
                                     jsonHint: "{\"text_en\":\"...\",\"back_translation_vi\":\"...\"}")
        guard let en = d["text_en"] as? String, !en.isEmpty else { throw LLMError.badOutput }
        return ReplyOption(textEn: en, backTranslationVi: (d["back_translation_vi"] as? String) ?? "")
    }

    // MARK: Parsing

    static func parsePolish(_ d: [String: Any]) -> PolishResult? {
        guard let p = d["polished"] as? String, !p.isEmpty else { return nil }
        return PolishResult(polished: p, backTranslationVi: (d["back_translation_vi"] as? String) ?? "",
                            notes: (d["notes_vi"] as? [String]) ?? [])
    }

    static func parseJSONObject(from text: String) -> [String: Any]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let data = String(text[a...b]).data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func parseOptions(_ any: Any) -> [ReplyOption]? {
        guard let d = any as? [String: Any], let arr = d["options"] as? [[String: Any]] else { return nil }
        let opts = arr.compactMap { o -> ReplyOption? in
            guard let en = o["text_en"] as? String, !en.isEmpty else { return nil }
            return ReplyOption(textEn: en, backTranslationVi: (o["back_translation_vi"] as? String) ?? "")
        }
        return opts.isEmpty ? nil : opts
    }

    /// Extracts the first {...} block from free text (models sometimes wrap JSON in prose or code fences).
    static func parseOptions(jsonFrom text: String) -> [ReplyOption]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let data = String(text[a...b]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return parseOptions(obj)
    }
}
