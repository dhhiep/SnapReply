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

    /// Fragment translation for early speech output: the text may start or end mid-sentence.
    static func phraseSystem(target: OutputLanguage) -> String {
        """
        You are a simultaneous interpreter. Translate the given fragment of live speech into \(target.english), to be read aloud right away. \
        The fragment may begin or end in the middle of a sentence: translate only what is there, do not complete it, \
        do not add or explain anything. Use the previous fragments only as context. Be short and natural for speech. \
        Output ONLY the translation.
        """
    }

    static func phrasePrompt(text: String, previous: [String]) -> String {
        var p = ""
        if !previous.isEmpty { p += "Previous fragments (context only):\n" + previous.joined(separator: "\n") + "\n\n" }
        return p + "Fragment:\n\(text)"
    }

    /// `askBack`: how to name the language of the original speech so each open question can also be written in it
    /// (nil when the spoken language equals the summary language).
    static func summarySystem(target: OutputLanguage, askBack: String? = nil) -> String {
        let L = target.english
        let openQuestions: String
        if let askBack {
            openQuestions = """
            **Open questions:** unresolved questions, each as TWO lines: a bullet line starting with "- " with the question in \(L), \
            then an indented line starting with "↳ " with the same question phrased naturally and politely in \(askBack), \
            ready for the user to ask the other person. Write "- None" (in \(L)) if none.
            """
        } else {
            openQuestions = "**Open questions:** bullet lines starting with \"- \" for unresolved questions. Write \"- None\" (in \(L)) if none."
        }
        return """
        You summarize a recorded conversation (meeting, call, or video) for a professional whose own language is \(L). \
        Input is a timestamped transcript (lines may be translated). Write in \(L), concise and concrete, plain text \
        (you may use **bold** for section titles). Use exactly these sections, each starting on its own line, titles in \(L):
        **Summary:** 3-5 sentences on what was discussed and the outcome.
        **Key points:** up to 8 bullet lines starting with "- " (decisions, facts, numbers, dates).
        **Action items:** bullet lines starting with "- " with owner and deadline if said. Write "- None" (in \(L)) if none.
        \(openQuestions)
        The transcript may contain recognition errors; do not invent facts that are not in it.
        """
    }

    /// Names the language open questions should also be written in, or nil when no second language is needed.
    /// For an auto-detected session the model is told to use the language of the sample original line.
    static func askBackLanguage(for session: TranscriptSession) -> String? {
        let target = session.target
        if session.sourceLanguage == "auto" {
            return session.segments.isEmpty ? nil : "the language of the ORIGINAL speech (see the original sample line)"
        }
        guard session.sourceLanguage != target.code else { return nil }
        return OutputLanguage.all.first { $0.code == session.sourceLanguage }?.english
    }

    /// Transcript text for the summary prompt, newest lines kept when it is too long.
    static func transcriptForSummary(_ session: TranscriptSession, since: Date? = nil, budget: Int = 24_000) -> String {
        var lines = session.sortedSegments.filter { since == nil || $0.createdAt > since! }.map { s -> String in
            let text = s.translation.isEmpty ? s.original : s.translation
            return "[\(MeetingExporter.clock(s.startOffset))] \(text)"
        }
        var total = lines.reduce(0) { $0 + $1.count + 1 }
        var dropped = false
        while total > budget, lines.count > 1 {
            total -= lines.removeFirst().count + 1
            dropped = true
        }
        var head = dropped ? "(earlier part omitted)\n" : ""
        if session.sourceLanguage == "auto", let sample = session.sortedSegments.last(where: { !$0.original.isEmpty })?.original {
            head += "Original sample line: \(sample)\n"
        }
        return head + lines.joined(separator: "\n")
    }
}
