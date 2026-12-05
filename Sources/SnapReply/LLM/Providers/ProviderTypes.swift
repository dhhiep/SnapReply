import Foundation

/// The AI backends the thread chat / drafts can use.
enum ProviderID: String, CaseIterable, Codable {
    case claude, codex, openai

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .openai: return "OpenAI API"
        }
    }

    /// Passed through as-is; "default" means "do not pass a model flag".
    static let defaultModel = "default"

    var staticModels: [String] {
        switch self {
        case .claude: return [Self.defaultModel, "sonnet", "opus", "haiku", "fable"]
        case .codex: return [Self.defaultModel]   // real list comes from CodexModels (account-specific)
        case .openai: return []
        }
    }
}

/// Provider + model chosen in the thread composer (persisted globally).
struct ProviderSelection: Equatable {
    var provider: ProviderID
    var model: String

    static let providerKey = "chatProvider"
    static func modelKey(_ p: ProviderID) -> String { "chatModel.\(p.rawValue)" }

    static var current: ProviderSelection {
        let p = ProviderID(rawValue: UserDefaults.standard.string(forKey: providerKey) ?? "") ?? .openai
        return ProviderSelection(provider: p, model: storedModel(p))
    }

    static func storedModel(_ p: ProviderID) -> String {
        let m = UserDefaults.standard.string(forKey: modelKey(p)) ?? ""
        // Codex models differ per account: a stale choice that is no longer offered falls back to the default.
        if p == .codex, m != ProviderID.defaultModel, !CodexModels.available().contains(m) { return ProviderID.defaultModel }
        if !m.isEmpty { return m }
        return p == .openai ? AppSettings.model : ProviderID.defaultModel
    }

    var label: String {
        model == ProviderID.defaultModel ? provider.title : "\(provider.title) · \(model)"
    }

    /// Model ids offered in the dropdown for a provider.
    static func models(for p: ProviderID) -> [String] {
        if p == .openai {
            var list = AppSettings.openAIModelList
            let chosen = storedModel(.openai)
            if !list.contains(chosen) { list.insert(chosen, at: 0) }
            return list
        }
        if p == .codex { return [ProviderID.defaultModel] + CodexModels.available() }
        var list = p.staticModels
        let chosen = storedModel(p)
        if !list.contains(chosen) { list.append(chosen) }
        return list
    }
}

enum ProviderAvailability {
    static func isAvailable(_ p: ProviderID) -> Bool {
        switch p {
        case .claude: return CLIPaths.claude != nil
        case .codex: return CLIPaths.codex != nil
        case .openai: return APIKeyStore.readKey() != nil
        }
    }

    static func statusText(_ p: ProviderID) -> String {
        if isAvailable(p) { return "" }
        switch p {
        case .claude, .codex: return tr(" (chưa cài)", " (not installed)")
        case .openai: return tr(" (chưa có key)", " (no key)")
        }
    }
}

/// Models the logged-in Codex account can use, read from Codex's own cache (`~/.codex/models_cache.json`,
/// entries with visibility "list"). Only model slugs are read; the cache is refreshed whenever Codex runs.
enum CodexModels {
    private static var cached: (mtime: Date, models: [String])?

    static func available() -> [String] {
        let url = URL(fileURLWithPath: NSHomeDirectory() + "/.codex/models_cache.json")
        let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
        if let c = cached, let mtime, c.mtime == mtime { return c.models }
        guard let data = try? Data(contentsOf: url) else { return [] }
        let models = parse(data)
        if let mtime { cached = (mtime, models) }
        return models
    }

    static func parse(_ data: Data) -> [String] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = j["models"] as? [[String: Any]] else { return [] }
        return list.compactMap { m in
            guard (m["visibility"] as? String) == "list", let slug = m["slug"] as? String, !slug.isEmpty else { return nil }
            return slug
        }
    }
}
