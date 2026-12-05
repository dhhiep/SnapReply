import Foundation

/// One earlier turn of a thread, reduced to the text the model needs.
enum ContextItem: Equatable {
    case theirs(String)    // gist of something they wrote
    case mine(String)      // a reply I actually sent
    case note(String)      // something I told the assistant in chat
    case assistant(String) // the assistant's earlier chat answer
    case summary(String)   // a generated summary of the thread so far
    case scout(String)     // what a /scout code investigation found
}

/// Builds the conversation context sent with chat / draft / summary requests.
/// Only text is used (never old screenshots). Pinned messages are always kept; the oldest other items are dropped
/// first when over budget.
enum ThreadContextBuilder {
    static let defaultBudget = 6000

    static func items(from messages: [ChatMessage], excluding excluded: Set<UUID> = []) -> [ContextItem] {
        var out: [ContextItem] = []
        for m in messages.sorted(by: { $0.createdAt < $1.createdAt }) {
            if excluded.contains(m.id) || m.pinned { continue }       // pinned ones go through pinnedLines
            if let item = item(for: m) { out.append(item) }
        }
        return out
    }

    /// Pinned messages, oldest first, as ready-to-send lines.
    static func pinnedLines(from messages: [ChatMessage], excluding excluded: Set<UUID> = []) -> [String] {
        messages.sorted(by: { $0.createdAt < $1.createdAt })
            .filter { $0.pinned && !excluded.contains($0.id) }
            .compactMap { item(for: $0).map { "[Pinned] " + line(for: $0, cap: 1500) } }
    }

    private static func item(for m: ChatMessage) -> ContextItem? {
        switch m.kind {
        case .capture:
            let t = m.explanation.isEmpty ? String(m.ocrText.prefix(600)) : m.explanation
            return t.isEmpty ? nil : .theirs(t)
        case .reply:
            if m.sent, m.options.indices.contains(m.chosenIndex) { return .mine(m.options[m.chosenIndex].textEn) }
            return nil
        case .chatUser:
            return m.content.isEmpty ? nil : .note(String(m.content.prefix(800)))
        case .chatAssistant:
            return m.content.isEmpty ? nil : .assistant(String(m.content.prefix(600)))
        case .summary:
            return m.content.isEmpty ? nil : .summary(String(m.content.prefix(1500)))
        case .scout:
            return m.content.isEmpty ? nil : .scout("Q: \(m.idea)\nA: " + String(m.content.prefix(1200)))
        case .polish:
            return nil
        }
    }

    private static func line(for item: ContextItem, cap: Int = .max) -> String {
        let text: String
        switch item {
        case .theirs(let t): text = "[Them, summary] " + t
        case .mine(let t): text = "[Me, sent] " + t
        case .note(let t): text = "[Me → assistant] " + t
        case .assistant(let t): text = "[Assistant] " + t
        case .summary(let t): text = "[Summary so far] " + t
        case .scout(let t): text = "[Code investigation] " + t
        }
        return String(text.prefix(cap))
    }

    /// Returns nil when there is nothing to say.
    static func build(_ items: [ContextItem], budget: Int = defaultBudget, pinned: [String] = []) -> String? {
        let pinnedUsed = pinned.reduce(0) { $0 + $1.count }
        let remaining = max(budget - pinnedUsed, 0)
        var lines: [String] = []
        var used = 0
        for it in items.reversed() {
            let l = line(for: it, cap: budget)
            if used + l.count > remaining, !lines.isEmpty { break }
            lines.append(l)
            used += l.count
        }
        let all = pinned + lines.reversed()
        return all.isEmpty ? nil : all.joined(separator: "\n")
    }
}
