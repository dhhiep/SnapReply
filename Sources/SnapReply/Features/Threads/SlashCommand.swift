import Foundation

/// Commands of the thread composer. A message without a command is a draft request (see `ThreadRoute`).
enum SlashCommand: String, CaseIterable {
    case draft, chat, polish, scout

    var name: String { "/" + rawValue }

    /// Shown next to the command in the suggestion list.
    var title: String {
        switch self {
        case .draft: return tr("Soạn câu trả lời từ ý của bạn (mặc định)", "Draft replies from your idea (default)")
        case .chat: return tr("Chat với AI về thread này", "Chat with the AI about this thread")
        case .polish: return tr("Sửa câu của bạn cho tự nhiên", "Polish your own text")
        case .scout: return tr("Hỏi về code đã đính kèm (chỉ đọc)", "Ask about the attached code (read-only)")
        }
    }

    var argumentHint: String {
        switch self {
        case .draft: return tr("<ý của bạn>", "<your idea>")
        case .chat: return tr("<câu hỏi>", "<question>")
        case .polish: return tr("<câu cần sửa>", "<text to improve>")
        case .scout: return tr("<câu hỏi về code>", "<question about the code>")
        }
    }

    /// Commands to offer while the user is still typing the command word (`/`, `/dr`, …); empty once a space follows.
    static func suggestions(for input: String) -> [SlashCommand] {
        guard input.hasPrefix("/"), !input.contains(where: \.isWhitespace) else { return [] }
        let typed = input.lowercased()
        return allCases.filter { $0.name.hasPrefix(typed) }
    }

    /// `(command, argument)` when the text starts with a known command word.
    static func parse(_ text: String) -> (SlashCommand, String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("/") else { return nil }
        let word = t.prefix { !$0.isWhitespace }.lowercased()
        guard let cmd = allCases.first(where: { $0.name == word }) else { return nil }
        return (cmd, String(t.dropFirst(word.count)).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// What a composer message should do.
enum ThreadRoute: Equatable {
    case draft(String)
    case chat(String)
    case polish(String)
    case scout(String)
    case missingArgument(SlashCommand)

    /// Plain text drafts a reply (the default); with no capture in the thread there is nothing to answer, so it chats instead.
    static func route(_ raw: String, hasCapture: Bool) -> ThreadRoute? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let (cmd, arg) = SlashCommand.parse(text) {
            if arg.isEmpty { return .missingArgument(cmd) }
            switch cmd {
            case .draft: return .draft(arg)
            case .chat: return .chat(arg)
            case .polish: return .polish(arg)
            case .scout: return .scout(arg)
            }
        }
        return hasCapture ? .draft(text) : .chat(text)
    }
}
