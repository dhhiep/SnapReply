import Foundation

/// /scout: a read-only investigation of attached code folders by an agentic CLI (Claude Code or Codex).
enum ScoutRunner {
    /// The OpenAI API has no file tools here, so scout uses the chosen CLI, else the first installed one.
    static func provider(for selected: ProviderSelection) -> ProviderSelection? {
        if selected.provider != .openai, ProviderAvailability.isAvailable(selected.provider) { return selected }
        if ProviderAvailability.isAvailable(.claude) { return ProviderSelection(provider: .claude, model: ProviderSelection.storedModel(.claude)) }
        if ProviderAvailability.isAvailable(.codex) { return ProviderSelection(provider: .codex, model: ProviderSelection.storedModel(.codex)) }
        return nil
    }

    static func run(_ sel: ProviderSelection, folders: [URL], prompt: String) async throws -> String {
        switch sel.provider {
        case .claude:
            let out = try await ClaudeCLI.run(system: PromptLibrary.scoutSystem, prompt: prompt, model: sel.model, agentFolders: folders)
            return out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .codex:
            var p = prompt
            if folders.count > 1 {
                p += "\n\nOther folders you may read too: " + folders.dropFirst().map(\.path).joined(separator: ", ")
            }
            p += "\n\nStay inside the folders named here. Do not read .env files, keys or credentials."
            return try await CodexCLI.run(system: PromptLibrary.scoutSystem, prompt: p, model: sel.model, workingRoot: folders.first)
        case .openai:
            throw LLMError.provider(tr("Scout cần Claude Code hoặc Codex.", "Scout needs Claude Code or Codex."))
        }
    }
}
