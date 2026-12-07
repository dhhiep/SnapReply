import Foundation

/// Prompts for live-transcript translation and session summaries.
enum MeetingPrompts {
    static func translateSystem(target: OutputLanguage) -> String {
        """
        You translate speech transcripts from live audio (meetings, calls, videos) into \(target.english). \
        The text comes from automatic speech recognition and may contain errors: use the previous lines to fix obvious \
        mishearings and keep names and technical terms consistent. Translate naturally and faithfully; do not summarize, \
        explain, or add anything. If the text is already in \(target.english), return it unchanged. \
        Output ONLY the translation of the last line.
        """
    }

    static func translatePrompt(text: String, previous: [String]) -> String {
        var p = ""
        if !previous.isEmpty { p += "Previous lines (context only, do not translate):\n" + previous.joined(separator: "\n") + "\n\n" }
        p += "Line to translate:\n\(text)"
        return p
    }

    static func summarySystem(target: OutputLanguage) -> String {
        let L = target.english
        return """
        You summarize a recorded conversation (meeting, call, or video) for a professional whose own language is \(L). \
        Input is a timestamped transcript (lines may be translated). Write in \(L), concise and concrete, plain text \
        (you may use **bold** for section titles). Use exactly these sections, each starting on its own line, titles in \(L):
        **Summary:** 3-5 sentences on what was discussed and the outcome.
        **Key points:** up to 8 bullet lines starting with "- " (decisions, facts, numbers, dates).
        **Action items:** bullet lines starting with "- " with owner and deadline if said. Write "- None" (in \(L)) if none.
        **Open questions:** bullet lines starting with "- " for unresolved questions. Write "- None" (in \(L)) if none.
        The transcript may contain recognition errors; do not invent facts that are not in it.
        """
    }

    /// Transcript text for the summary prompt, newest lines kept when it is too long.
    static func transcriptForSummary(_ session: TranscriptSession, budget: Int = 24_000) -> String {
        var lines = session.sortedSegments.map { s -> String in
            let text = s.translation.isEmpty ? s.original : s.translation
            return "[\(MeetingExporter.clock(s.startOffset))] \(text)"
        }
        var total = lines.reduce(0) { $0 + $1.count + 1 }
        var dropped = false
        while total > budget, lines.count > 1 {
            total -= lines.removeFirst().count + 1
            dropped = true
        }
        return (dropped ? "(earlier part omitted)\n" : "") + lines.joined(separator: "\n")
    }
}
