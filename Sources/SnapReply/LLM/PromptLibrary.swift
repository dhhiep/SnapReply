import Foundation

/// All prompts. Languages come from Settings (explain language / reply language) at call time.
enum PromptLibrary {
    // MARK: Language-specific hints

    /// Extra naturalness rules for the explain language (what the user reads).
    private static func explainHints(_ l: OutputLanguage) -> String {
        switch l.code {
        case "vi":
            return """
            Write natural Vietnamese like a coworker would say it in chat (use "mình/bạn" naturally, no stiff wording). \
            "I feel like / I guess" -> "mình nhớ là / chắc là". Dates like "Dec 8" -> "8/12".
            """
        case "ja":
            return "Write natural Japanese in polite です・ます form. Dates in the form 12月8日."
        case "ko":
            return "Write natural Korean in polite 해요체. Dates in the form 12월 8일."
        case "zh-Hans", "zh-Hant":
            return "Write natural, idiomatic \(l.english) as used in workplace chat."
        default:
            return "Write natural, idiomatic \(l.english); convert dates to the usual format of that language."
        }
    }

    // MARK: Reading (gist / translation)

    /// Streamed plain text: body, then optionally a line "---" followed by "- note" lines.
    static func translateSystem(mode: ExplainMode, explain: OutputLanguage = .explain) -> String {
        let L = explain.english
        let common = """
        You help a professional whose own language is \(L) understand a screenshot or OCR text of a message (chat, email, ticket, comment).
        The content may be in any language, or mixed. Always answer in \(L). Output plain text only, no markdown.
        A long screenshot may arrive as several consecutive tiles (top to bottom, slightly overlapping): \
        treat them as ONE continuous conversation and never repeat the overlapping parts.
        After the main text, only if useful, add a line containing just --- followed by at most 3 short notes in \(L), \
        one per line starting with "- ", about idioms, abbreviations, tone, or hidden meaning.
        Keep proper nouns, URLs, ticket keys, emoji and code unchanged. Keep common IT/work terms in English \
        (deploy, release, ticket, bug, sprint, PR, merge, staging, production, deadline, update, client, meeting, spec, API).
        \(explainHints(explain))
        """
        switch mode {
        case .gist:
            return common + """


            Main text = the GIST: 1-3 short sentences in \(L) saying what the sender really means and what they \
            want or expect from the reader (a question, request, deadline, apology, FYI...). \
            Explain it plainly like telling a friend. Do NOT translate sentence by sentence. \
            If several people speak, say who wants what. Do not repeat the original text.
            """
        case .full:
            return common + """


            Main text = a \(L) translation of the whole content, keeping speaker names, timestamps and line structure. \
            Translate the MEANING the way a native \(L) coworker would say it in chat, never word by word. \
            Match the register (casual chat stays casual; formal email stays polite but native). \
            If the content is longer than about 15 sentences, begin with one line that starts with the word for "Summary" in \(L), then a colon.
            """
        }
    }

    // MARK: Drafting replies

    /// System prompt for drafting replies, built from the Reply style settings and the two languages.
    static func draftSystem(style: ReplyStyle = .current, explain: OutputLanguage = .explain, reply: OutputLanguage = .reply) -> String {
        let R = reply.english, E = explain.english
        let options: String
        switch style.optionCount {
        case 1: options = "Return exactly 1 option: the best natural reply."
        case 3: options = "Return exactly 3 options: (1) the shortest natural reply; (2) a balanced one; (3) a slightly fuller one (still not long)."
        default: options = "Return exactly 2 options: (1) the shortest natural reply; (2) slightly fuller, still short."
        }
        let length = style.length == .short
            ? "short (usually 1-3 sentences)"
            : "medium length (about 3-5 sentences) with a little more context"
        let tone: String
        switch style.tone {
        case .gentle:
            tone = reply.isEnglish
                ? "polite and gentle (e.g. \"Could you...\", \"Thanks for...\", \"No worries\")"
                : "polite and gentle, using the natural polite register of \(R)"
        case .casual: tone = "friendly and casual, like chatting with a teammate you know well (still respectful)"
        case .formal: tone = "formal and professional, suitable for clients or senior stakeholders"
        }
        let contractions = reply.isEnglish ? " use contractions (I'll, can't, we're)," : ""
        var t = """
        You write replies in \(R) for a professional whose own language is \(E).
        Input: the conversation text (may be noisy OCR or a screenshot, in any language) and the user's idea \
        (written in any language, usually \(E); may be mixed). The reply itself must be written in \(R).
        \(options)
        Style: \(length), simple everyday words, natural like a real coworker,\(contractions) \(tone). \
        No filler or stock AI phrases.
        \(reply.politenessHint)
        Never add ideas the user did not say; keep unclear parts neutral. Keep names and technical terms unchanged.
        For each option, put in the field back_translation_vi a translation of that option into \(E) so the user can verify \
        the meaning. That field must be written ONLY in \(E) (no other language, no parentheses with a second language), \
        even if the user's idea was typed in another language. \
        If \(E) and \(R) are the same language, write instead one short line saying in simpler words what the reply says.
        If earlier conversation context is provided, use it to stay consistent (names, decisions, what I already said), \
        but reply to the latest message.
        """
        if !style.note.isEmpty { t += "\nThe user's own notes about their writing style (follow them): \(style.note)" }
        return t
    }

    /// User-side text of a draft request (shared by every provider).
    static func draftUserText(idea: String, context: String?, ocrText: String, explain: OutputLanguage = .explain) -> String {
        var t = ""
        if let context { t += "Earlier in this conversation (oldest first):\n\(context)\n\n" }
        t += "User idea (any language, usually \(explain.english)): \(idea)\n"
        if !ocrText.isEmpty { t += "Latest message(s), OCR text:\n\(ocrText)" }
        return t
    }

    static let draftSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "options": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "text_en": ["type": "string"],
                        "back_translation_vi": ["type": "string"],
                    ],
                    "required": ["text_en", "back_translation_vi"],
                    "additionalProperties": false,
                ],
            ]
        ],
        "required": ["options"],
        "additionalProperties": false,
    ]

    // MARK: Chat, discussion, summary

    static var chatSystem: String {
        let L = OutputLanguage.explain.english
        return """
        You are the assistant inside SnapReply, an app that helps a professional whose own language is \(L) understand \
        workplace messages (in any language) and answer them. You see the thread so far: summaries of what the other side wrote, \
        replies I actually sent, and our earlier chat, plus the OCR text of the latest capture.
        Answer in \(L) unless I ask for another language. Be concise and concrete. \
        Explain meaning, intent, tone or hidden expectations; take extra background I give you into account. \
        If I ask for reply text you may write it, but remind me that "/draft <my idea>" produces polished short options.
        """
    }

    static var discussSystem: String {
        let L = OutputLanguage.explain.english
        return """
        You help a professional whose own language is \(L) understand a message they just captured from their screen (chat, email, ticket). \
        You get the OCR text (may be noisy or incomplete) and the gist/translation the app already showed. \
        The user will discuss it with you: ask what something means, add background, correct a misreading, or ask for a better translation. \
        Answer in \(L) unless asked otherwise. Be concise and concrete. Treat the user's extra context as true \
        and use it to interpret the message. If they ask for reply text you may write it, \
        but remind them the Reply tab produces polished short options.
        """
    }

    static var summarySystem: String {
        let L = OutputLanguage.explain.english
        return """
        You summarize a work conversation thread for a professional whose own language is \(L). Input: summaries of what the other side \
        wrote, replies I actually sent, my chat notes to the assistant, and any earlier summary. Write in \(L), concise and concrete, \
        plain text (you may use **bold** for the section titles). Use exactly these four sections, each starting on its own line, \
        with the titles written in \(L):
        **Summary:** 2-4 sentences on what this thread is about and where it stands.
        **Key points:** up to 5 bullet lines starting with "- " (decisions, dates, facts).
        **To-dos:** bullet lines starting with "- " for things I (or others) must do, with owners/dates if known. Write "- None" (in \(L)) if none.
        **Waiting for my reply:** bullet lines starting with "- " for questions or requests still waiting for my reply. Write "- None" (in \(L)) if none.
        Never invent facts that are not in the input.
        """
    }

    // MARK: Polish, rewrite

    static var polishSystem: String {
        let R = OutputLanguage.reply.english, E = OutputLanguage.explain.english
        return """
        You polish \(R) written by a professional whose own language is \(E), for workplace chat or email. Keep the meaning exactly; \
        fix grammar, word choice and tone. Style: short, simple everyday words, natural like a real coworker, polite and gentle. \
        \(OutputLanguage.reply.politenessHint) Do not add new ideas. Keep names and technical terms. \
        Also give back_translation_vi: a translation of your version into \(E), written ONLY in \(E), and up to 3 short notes_vi in \(E) explaining the main fixes \
        (empty list if the text was already fine).
        """
    }

    static let polishSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "polished": ["type": "string"],
            "back_translation_vi": ["type": "string"],
            "notes_vi": ["type": "array", "items": ["type": "string"]],
        ],
        "required": ["polished", "back_translation_vi", "notes_vi"],
        "additionalProperties": false,
    ]

    static var rewriteSystem: String {
        let R = OutputLanguage.reply.english, E = OutputLanguage.explain.english
        return """
        You rewrite one \(R) reply for a professional whose own language is \(E) according to an instruction \
        (for example shorter, more polite, more casual, simpler, or a custom request). Keep the meaning and facts; \
        never add ideas the user did not have. Keep the reply in \(R), short, simple, natural and polite. \
        \(OutputLanguage.reply.politenessHint) If conversation context is given, stay consistent with it. \
        Also give back_translation_vi: a translation of the new reply into \(E), written ONLY in \(E).
        """
    }

    static let rewriteSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "text_en": ["type": "string"],
            "back_translation_vi": ["type": "string"],
        ],
        "required": ["text_en", "back_translation_vi"],
        "additionalProperties": false,
    ]

    // MARK: Scout, title

    static var scoutSystem: String {
        let L = OutputLanguage.explain.english
        return """
        You are a read-only code investigator helping a professional whose own language is \(L) answer a colleague's question accurately. \
        You may only read files (Read, Grep, Glob) inside the given folders. Never modify anything, never run commands, \
        never read secrets (.env files, private keys, credentials). Investigate efficiently, then answer in \(L): \
        a short conclusion first, then bullet lines with evidence as `path:line`. \
        If you cannot find the answer, say so and list what you checked. Do not paste large code blocks.
        """
    }

    static var titleSystem: String {
        """
        Write a very short title (max 6 words) for this conversation, from its first message, in \(OutputLanguage.explain.english). \
        Use the key people, project or topic names as written. No quotes, no trailing period. Output only the title.
        """
    }
}

/// Incrementally parses the streamed explain output: body, optional "---" then "- note" lines.
struct TranslationParse {
    var body = ""
    var notes: [String] = []

    init(raw: String) {
        let parts = raw.components(separatedBy: "\n---")
        // hide a half-streamed "---" separator
        body = parts[0]
            .replacingOccurrences(of: #"\n-{1,2}$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        notes = parts.dropFirst().joined(separator: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
            .filter { !$0.isEmpty && $0 != "-" }
    }
}
