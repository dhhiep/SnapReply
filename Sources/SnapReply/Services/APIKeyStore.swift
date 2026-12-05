import Foundation

/// OpenAI API key kept in the app's own settings (UserDefaults).
/// Deliberately NOT the Keychain: no access prompts and nothing is lost when the app is rebuilt/re-signed.
/// Trade-off: the key is stored unencrypted in the app's preferences file.
enum APIKeyStore {
    static let defaultsKey = "openaiAPIKey"

    static func readKey() -> String? {
        let s = UserDefaults.standard.string(forKey: defaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty == false) ? s : nil
    }

    @discardableResult
    static func saveKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        UserDefaults.standard.set(trimmed, forKey: defaultsKey)
        return true
    }

    static func deleteKey() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}
