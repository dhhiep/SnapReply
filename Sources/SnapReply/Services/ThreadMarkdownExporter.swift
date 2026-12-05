import Foundation

/// Plain Markdown export of a thread (images are not embedded; their text/gist is).
enum ThreadMarkdownExporter {
    static func markdown(for thread: ChatThread) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"

        var out = ["# \(thread.title)", "", "_Exported \(f.string(from: Date())) · \(thread.messages.count) items_", ""]
        for m in thread.sortedMessages {
            let time = f.string(from: m.createdAt)
            let pin = m.pinned ? " 📌" : ""
            switch m.kind {
            case .capture:
                out += ["### Capture · \(time)\(pin)", ""]
                out.append(m.explanation.isEmpty ? "_(no gist)_" : m.explanation)
                for n in m.notes { out.append("- 💡 \(n)") }
            case .chatUser:
                out.append("**Me** · \(time)\(pin): \(oneLine(m.content))")
            case .chatAssistant:
                out.append("**Assistant**\(m.viaLabel.isEmpty ? "" : " (\(m.viaLabel))")\(pin): \(oneLine(m.content))")
            case .reply:
                out += ["### Reply · \(time)\(pin)", "", "Idea: \(oneLine(m.idea))", ""]
                for (i, o) in m.options.enumerated() {
                    let sent = m.sent && m.chosenIndex == i
                    out.append("- \(sent ? "✅ **Sent:** " : "")\(oneLine(o.textEn))")
                    if !o.backTranslationVi.isEmpty { out.append("  - _\(oneLine(o.backTranslationVi))_") }
                }
            case .summary:
                out += ["## Summary · \(time)\(pin)", "", m.content]
            case .scout:
                out += ["### Scout · \(time)\(pin)", "", "Question: \(oneLine(m.idea))"]
                if !m.notes.isEmpty { out.append("Folders: \(m.notes.joined(separator: ", "))") }
                out += ["", m.content]
            case .polish:
                out += ["### Polish · \(time)", "", "Original: \(oneLine(m.idea))", ""]
                for o in m.options {
                    out.append("- **Polished:** \(oneLine(o.textEn))")
                    if !o.backTranslationVi.isEmpty { out.append("  - _\(oneLine(o.backTranslationVi))_") }
                }
                for n in m.notes { out.append("- 💡 \(n)") }
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func fileName(for thread: ChatThread) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines)
        let base = thread.title.components(separatedBy: bad).joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return (base.isEmpty ? "thread" : String(base.prefix(60))) + ".md"
    }
}
