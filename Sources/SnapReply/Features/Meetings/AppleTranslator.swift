import Foundation
import Translation

enum AppleTranslationStatus: Equatable {
    case ready            // language pack installed: translation runs on this Mac
    case needsDownload    // pair supported, pack not installed yet
    case unsupported      // Apple cannot translate this pair
    case notApplicable    // spoken language is Auto, same as target, or macOS < 26
}

/// On-device translation with Apple's Translation framework: no network, no API cost, tens of milliseconds.
/// Used for the live line and for early speech; the displayed per-sentence translation still comes from OpenAI.
@available(macOS 26, *)
@MainActor
final class AppleTranslator {
    static let shared = AppleTranslator()
    private var sessions: [String: TranslationSession] = [:]

    static func language(_ code: String) -> Locale.Language { Locale.Language(identifier: code) }

    static func status(from source: String, to target: String) async -> AppleTranslationStatus {
        guard source != "auto", source != target else { return .notApplicable }
        switch await LanguageAvailability().status(from: language(source), to: language(target)) {
        case .installed: return .ready
        case .supported: return .needsDownload
        default: return .unsupported
        }
    }

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        let key = "\(source)>\(target)"
        let session = sessions[key] ?? TranslationSession(installedSource: Self.language(source), target: Self.language(target))
        sessions[key] = session
        return try await session.translate(text).targetText
    }
}

/// Which engine translates the live line and the phrases that are read aloud.
enum LiveTranslator: String, CaseIterable {
    case apple, openai

    static let key = "meetingLiveTranslator"
    /// "Apple only": speech recognition, translation and speech all on this Mac; nothing is sent to OpenAI.
    static let appleOnlyKey = "meetingAppleOnly"
    static var appleOnly: Bool { UserDefaults.standard.bool(forKey: appleOnlyKey) }
    static var current: LiveTranslator { LiveTranslator(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .apple }

    var title: String {
        switch self {
        case .apple: return tr("Apple (trên máy, nhanh nhất)", "Apple (on-device, fastest)")
        case .openai: return "OpenAI"
        }
    }
}
