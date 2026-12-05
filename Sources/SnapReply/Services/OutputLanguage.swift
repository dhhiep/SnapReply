import Foundation

/// A language the AI can write in. Two are chosen in Settings:
/// the *explain* language (gist, translation, chat, summary, notes, back-translations of replies)
/// and the *reply* language (what drafted replies are written in).
struct OutputLanguage: Identifiable, Hashable {
    let code: String
    let english: String      // used inside prompts
    let native: String       // shown in menus
    var id: String { code }

    var display: String { native == english ? english : "\(native) (\(english))" }

    /// Short label for tight UI, e.g. "VI", "JA", "ZH-HANS".
    var short: String { code.uppercased() }

    static let all: [OutputLanguage] = [
        .init(code: "vi", english: "Vietnamese", native: "Tiếng Việt"),
        .init(code: "en", english: "English", native: "English"),
        .init(code: "ja", english: "Japanese", native: "日本語"),
        .init(code: "ko", english: "Korean", native: "한국어"),
        .init(code: "zh-Hans", english: "Simplified Chinese", native: "简体中文"),
        .init(code: "zh-Hant", english: "Traditional Chinese", native: "繁體中文"),
        .init(code: "fr", english: "French", native: "Français"),
        .init(code: "de", english: "German", native: "Deutsch"),
        .init(code: "es", english: "Spanish", native: "Español"),
        .init(code: "pt", english: "Portuguese", native: "Português"),
        .init(code: "it", english: "Italian", native: "Italiano"),
        .init(code: "nl", english: "Dutch", native: "Nederlands"),
        .init(code: "ru", english: "Russian", native: "Русский"),
        .init(code: "tr", english: "Turkish", native: "Türkçe"),
        .init(code: "pl", english: "Polish", native: "Polski"),
        .init(code: "th", english: "Thai", native: "ไทย"),
        .init(code: "id", english: "Indonesian", native: "Bahasa Indonesia"),
        .init(code: "hi", english: "Hindi", native: "हिन्दी"),
        .init(code: "ar", english: "Arabic", native: "العربية"),
    ]

    static let vietnamese = all[0]
    static let englishLanguage = all[1]

    static func named(_ code: String?, fallback: OutputLanguage) -> OutputLanguage {
        all.first { $0.code == code } ?? fallback
    }

    static let explainKey = "explainLanguage"
    static let replyKey = "replyLanguage"

    /// Language of gist / translation / chat / summaries (default Vietnamese).
    static var explain: OutputLanguage { named(UserDefaults.standard.string(forKey: explainKey), fallback: .vietnamese) }
    /// Language drafted replies are written in (default English).
    static var reply: OutputLanguage { named(UserDefaults.standard.string(forKey: replyKey), fallback: .englishLanguage) }

    var isEnglish: Bool { code == "en" }
    var isVietnamese: Bool { code == "vi" }

    /// Register guidance for languages where politeness level is grammatical.
    var politenessHint: String {
        switch code {
        case "ja": return "Use an appropriate Japanese politeness level (です・ます form; keigo for formal situations)."
        case "ko": return "Use an appropriate Korean speech level (해요체 for polite-casual, 합쇼체 for formal)."
        case "th": return "Use appropriate polite particles (ครับ/ค่ะ) as suits the situation."
        case "de", "fr", "es", "pt", "it", "nl", "ru", "pl", "tr":
            return "Choose the formal or informal \"you\" that suits a workplace relationship."
        default: return ""
        }
    }
}
