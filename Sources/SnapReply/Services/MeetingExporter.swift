import Foundation

enum MeetingExportMode: String, CaseIterable {
    case original, translation, both
}

/// Markdown export of a transcription session with timestamps.
enum MeetingExporter {
    /// 0:07 or 1:02:09
    static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func markdown(for session: TranscriptSession, mode: MeetingExportMode, includeSummary: Bool = true) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let source = session.sourceLanguage == "auto" ? "auto-detected"
            : (OutputLanguage.all.first { $0.code == session.sourceLanguage }?.english ?? session.sourceLanguage)
        let segs = session.sortedSegments

        var out = ["# \(session.title)", "",
                   "_Recorded \(f.string(from: session.createdAt)) · \(clock(session.totalSeconds)) · source: \(source) · \(segs.count) segments_", ""]
        if includeSummary, !session.summary.isEmpty {
            let scope = session.summaryFromOffset > 0 ? " (from \(clock(session.summaryFromOffset)) on)" : ""
            out += ["## Summary\(scope)", "", session.summary, ""]
        }
        out += ["## Transcript", ""]
        for s in segs {
            let t = "`[\(clock(s.startOffset))]`"
            let translated = s.translation.isEmpty ? "_(not translated)_" : oneLine(s.translation)
            switch mode {
            case .original:
                out.append("\(t) \(oneLine(s.original))")
            case .translation:
                out.append("\(t) \(translated)")
            case .both:
                out.append("\(t) \(oneLine(s.original))")
                out.append("  - \(translated)")
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ")
    }

    static func fileName(for session: TranscriptSession, mode: MeetingExportMode) -> String {
        let safe = session.title.replacingOccurrences(of: #"[/\\:?*"<>|]"#, with: "-", options: .regularExpression)
        let suffix = mode == .both ? "" : "-\(mode.rawValue)"
        return "\(safe)\(suffix).md"
    }
}
