import Foundation

enum PromptLibrary {
    /// Streamed plain text: body, then optionally a line "---" followed by "- note" lines.
    static func translateSystem(mode: ExplainMode) -> String {
        let common = """
        You help a Vietnamese professional understand a screenshot or OCR text of a message (chat, email, ticket, comment).
        The content may be English, Vietnamese, or mixed. Always answer in Vietnamese. Output plain text only, no markdown.
        A long screenshot may arrive as several consecutive tiles (top to bottom, slightly overlapping): \
        treat them as ONE continuous conversation and never repeat the overlapping parts.
        After the main text, only if useful, add a line containing just --- followed by at most 3 short Vietnamese notes, \
        one per line starting with "- ", about idioms, abbreviations, tone, or hidden meaning.
        Keep proper nouns, URLs, ticket keys, emoji and code unchanged. Keep common IT/work terms in English \
        (deploy, release, ticket, bug, sprint, PR, merge, staging, production, deadline, update, client, meeting, spec, API).
        """
        switch mode {
        case .gist:
            return common + """

            Main text = the GIST: 1-3 short Vietnamese sentences saying what the sender really means and what they \
            want or expect from the reader (a question, request, deadline, apology, FYI...). \
            Explain it plainly like telling a friend. Do NOT translate sentence by sentence. \
            If several people speak, say who wants what. Do not repeat the original text.
            """
        case .full:
            return common + """

            Main text = a Vietnamese translation of the whole content, keeping speaker names, timestamps and line structure. \
            Translate the MEANING the way a Vietnamese coworker would say it in chat, never word by word. \
            Match the register (casual chat stays casual: use "mình/bạn" naturally; formal email stays polite but native). \
            Dates like "Dec 8" -> "8/12". "I feel like / I guess" -> natural Vietnamese ("mình nhớ là", "chắc là"). \
            If the content is longer than about 15 sentences, begin with one line starting with "Tóm tắt: ".
            """
        }
    }

    /// System prompt for drafting replies, built from the user's Reply style settings.
    static func draftSystem(style: ReplyStyle = .current) -> String {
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
        case .gentle: tone = "polite and gentle (e.g. \"Could you...\", \"Thanks for...\", \"No worries\")"
        case .casual: tone = "friendly and casual, like chatting with a teammate you know well (still respectful)"
        case .formal: tone = "formal and professional, suitable for clients or senior stakeholders"
        }
        var t = """
        You write English replies for a Vietnamese professional.
        Input: the conversation text (may be noisy OCR or a screenshot) and the user's idea in Vietnamese (may mix English).
        \(options)
        Style: \(length), simple everyday words, natural like a real coworker, use contractions \
        (I'll, can't, we're), \(tone). \
        No filler or AI-sounding phrases ("I hope this message finds you well", "Certainly!").
        Never add ideas the user did not say; keep unclear parts neutral. Keep names and technical terms unchanged.
        Give each option a Vietnamese back_translation_vi so the user can verify the meaning.
        If earlier conversation context is provided, use it to stay consistent (names, decisions, what I already said), \
        but reply to the latest message.
        """
        if !style.note.isEmpty { t += "\nThe user's own notes about their writing style (follow them): \(style.note)" }
        return t
    }

    /// User-side text of a draft request (shared by every provider).
    static func draftUserText(idea: String, context: String?, ocrText: String) -> String {
        var t = ""
        if let context { t += "Earlier in this conversation (oldest first):\n\(context)\n\n" }
        t += "User idea (Vietnamese): \(idea)\n"
        if !ocrText.isEmpty { t += "Latest message(s), OCR text:\n\(ocrText)" }
        return t
    }

    static let chatSystem = """
    You are the assistant inside SnapReply, an app that helps a Vietnamese professional understand English workplace \
    messages and answer them. You see the thread so far: summaries of what the other side wrote, replies I actually \
    sent, and our earlier chat, plus the OCR text of the latest capture.
    Answer in Vietnamese unless I ask for another language. Be concise and concrete. \
    Explain meaning, intent, tone or hidden expectations; take extra background I give you into account. \
    If I ask for reply text you may write it, but remind me that "/draft <my idea>" produces polished short options.
    """

    static let discussSystem = """
    You help a Vietnamese professional understand a message they just captured from their screen (chat, email, ticket). \
    You get the OCR text (may be noisy or incomplete) and the gist/translation the app already showed. \
    The user will discuss it with you: ask what something means, add background, correct a misreading, or ask for a better translation. \
    Answer in Vietnamese unless asked otherwise. Be concise and concrete. Treat the user's extra context as true \
    and use it to interpret the message. If they ask for reply text you may write it, \
    but remind them the Reply tab produces polished short options.
    """

    static let summarySystem = """
    You summarize a work conversation thread for a Vietnamese professional. Input: summaries of what the other side wrote, \
    replies I actually sent, my chat notes to the assistant, and any earlier summary. Write in Vietnamese, concise and concrete, \
    plain text (you may use **bold** for labels). Use exactly these sections, each starting on its own line:
    **Tóm tắt:** 2-4 sentences on what this thread is about and where it stands.
    **Ý chính:** up to 5 bullet lines starting with "- " (decisions, dates, facts).
    **Việc cần làm:** bullet lines starting with "- " for things I (or others) must do, with owners/dates if known. Write "- Không có" if none.
    **Đang chờ mình trả lời:** bullet lines starting with "- " for questions or requests still waiting for my reply. Write "- Không có" if none.
    Never invent facts that are not in the input.
    """

    static let polishSystem = """
    You polish English written by a Vietnamese professional for workplace chat or email. Keep the meaning exactly; \
    fix grammar, word choice and tone. Style: short, simple everyday words, natural like a real coworker, contractions, \
    polite and gentle. Do not add new ideas. Keep names and technical terms. \
    Also give a Vietnamese back_translation_vi of your version, and up to 3 short Vietnamese notes_vi explaining the main fixes \
    (empty list if the text was already fine).
    """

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

    static let rewriteSystem = """
    You rewrite one English reply for a Vietnamese professional according to an instruction \
    (for example shorter, more polite, more casual, simpler, or a custom request). Keep the meaning and facts; \
    never add ideas the user did not have. Style stays short, simple, natural, polite and gentle with contractions. \
    If conversation context is given, stay consistent with it. Also give a Vietnamese back_translation_vi.
    """

    static let rewriteSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "text_en": ["type": "string"],
            "back_translation_vi": ["type": "string"],
        ],
        "required": ["text_en", "back_translation_vi"],
        "additionalProperties": false,
    ]

    static let scoutSystem = """
    You are a read-only code investigator helping a Vietnamese professional answer a colleague's question accurately. \
    You may only read files (Read, Grep, Glob) inside the given folders. Never modify anything, never run commands, \
    never read secrets (.env files, private keys, credentials). Investigate efficiently, then answer in Vietnamese: \
    a short conclusion first, then bullet lines with evidence as `path:line`. \
    If you cannot find the answer, say so and list what you checked. Do not paste large code blocks.
    """

    static let titleSystem = """
    Write a very short title (max 6 words) for this conversation, from its first message. \
    Use the key people, project or topic names as written (keep English names in English). \
    No quotes, no trailing period. Output only the title.
    """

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
