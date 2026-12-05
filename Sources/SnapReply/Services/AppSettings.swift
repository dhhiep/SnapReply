import Foundation

enum AppLanguage: String, CaseIterable {
    case vi, en
    var displayName: String { self == .vi ? "Tiếng Việt" : "English" }
}

/// Inline UI translation: `tr("Tiếng Việt", "English")`. Reads the current setting at call time;
/// views subscribe to the setting with @AppStorage(AppSettings.languageKey) so they re-render on change.
func tr(_ vi: String, _ en: String) -> String {
    AppSettings.language == .vi ? vi : en
}

enum ExplainMode: String, CaseIterable {
    case gist   // short "what do they mean / want"
    case full   // full natural translation
}

/// UserDefaults-backed settings. Keys match the @AppStorage keys used by the Settings view.
enum AppSettings {
    static let modelKey = "openaiModel"
    static let sendImageKey = "sendImageToLLM"
    static let explainModeKey = "explainMode"
    static let languageKey = "appLanguage"
    static let imageRetentionKey = "imageRetentionDays"
    static let defaultModel = "gpt-4.1-mini"

    /// Days to keep thread screenshots (text is kept). 0 = forever. Default 30.
    static var imageRetentionDays: Int {
        UserDefaults.standard.object(forKey: imageRetentionKey) == nil ? 30 : UserDefaults.standard.integer(forKey: imageRetentionKey)
    }

    /// Chat-capable OpenAI models last fetched in Settings (falls back to a short built-in list).
    static let openAIModelListKey = "openaiModelList"
    static var openAIModelList: [String] {
        get {
            let l = UserDefaults.standard.stringArray(forKey: openAIModelListKey) ?? []
            return l.isEmpty ? ModelCatalog.fallback : l
        }
        set { UserDefaults.standard.set(newValue, forKey: openAIModelListKey) }
    }

    /// Code folders that threads can attach for /scout (shared list; each thread picks from it).
    static let scoutFoldersKey = "scoutFolders"
    static var scoutFolders: [String] {
        get { UserDefaults.standard.stringArray(forKey: scoutFoldersKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: scoutFoldersKey) }
    }

    static var language: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: languageKey) ?? "") ?? .vi
    }

    static var explainMode: ExplainMode {
        ExplainMode(rawValue: UserDefaults.standard.string(forKey: explainModeKey) ?? "") ?? .gist
    }

    static var model: String {
        let m = UserDefaults.standard.string(forKey: modelKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return m.isEmpty ? defaultModel : m
    }

    /// true  = send the screenshot to the LLM for translation (best layout understanding)
    /// false = OCR only, the image never leaves the machine
    static var sendImage: Bool {
        UserDefaults.standard.object(forKey: sendImageKey) == nil ? true : UserDefaults.standard.bool(forKey: sendImageKey)
    }
}

extension Notification.Name {
    static let languageChanged = Notification.Name("SnapReplyLanguageChanged")
}
