import AVFoundation
import Foundation

/// Ordered queue of lines waiting to be spoken. Pure logic, so it can be tested without audio.
struct SpeechQueue {
    struct Item: Equatable { var order: Double; var text: String }

    private(set) var items: [Item] = []
    var maxPending = 3          // beyond this the oldest lines are dropped: better to skip than to fall minutes behind
    var keepAfterTrim = 2

    var count: Int { items.count }

    /// Inserts by `order` (segment start), because parallel translations can finish out of order.
    mutating func push(order: Double, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let i = items.firstIndex { $0.order > order } ?? items.count
        items.insert(Item(order: order, text: t), at: i)
        if items.count > maxPending { items.removeFirst(items.count - keepAfterTrim) }
    }

    mutating func pop() -> Item? { items.isEmpty ? nil : items.removeFirst() }
    mutating func clear() { items.removeAll() }

    /// Speaker-chosen base rate (AVSpeechUtterance scale: 0.5 is the system's normal speed).
    static let rateKey = "meetingSpeakRate"
    static let rateRange: ClosedRange<Float> = 0.4...0.8
    static let defaultRate: Float = 0.55

    static var baseRate: Float {
        let v = UserDefaults.standard.object(forKey: rateKey) as? Double
        return min(rateRange.upperBound, max(rateRange.lowerBound, Float(v ?? Double(defaultRate))))
    }

    /// Speech volume, 0...1 (AVSpeechUtterance.volume; relative to the system output volume).
    static let volumeKey = "meetingSpeakVolume"
    static var volume: Float {
        let v = UserDefaults.standard.object(forKey: volumeKey) as? Double
        return min(1, max(0, Float(v ?? 1)))
    }

    /// Speak faster the more lines are waiting: up to +0.12 above the chosen rate, never above 0.9.
    static func rate(pending: Int, base: Float = SpeechQueue.baseRate) -> Float {
        min(0.9, base + min(0.12, 0.045 * Float(pending)))
    }
}

/// Decides how much of the sentence being spoken is stable enough to translate and read early.
enum PhraseCutter {
    private static let punctuation = CharacterSet(charactersIn: ".,!?;:…。、！？")
    /// Words in front of which a new clause usually starts (English); a natural place to cut without punctuation.
    private static let boundaries: Set<String> = ["and", "but", "so", "because", "which", "that", "when", "if", "then", "while",
                                                  "or", "however", "although", "since", "where", "who"]

    /// Number of words (from the start of the sentence) that can be read now, or nil to keep waiting.
    /// Only the first `stableCount` words are trusted (the engine may still revise the rest). Within them, the cut is
    /// 1. after the last punctuation mark (≥ 2 new words, or a sentence end), else
    /// 2. before the last clause word (and, but, because…) with ≥ 3 new words before it, else
    /// 3. at the stable end once `fallbackWords` new words have piled up.
    static func cut(words: [String], alreadySpoken: Int, stableCount: Int, fallbackWords: Int = 4) -> Int? {
        let limit = min(words.count, stableCount)
        guard limit > alreadySpoken else { return nil }

        for i in stride(from: limit, to: alreadySpoken, by: -1) {
            guard let last = words[i - 1].unicodeScalars.last, punctuation.contains(last) else { continue }
            let endsSentence = words[i - 1].last.map { ".!?。！？".contains($0) } ?? false
            if i - alreadySpoken >= 2 || endsSentence { return i }
        }
        let upper = min(limit, words.count - 1)
        if upper >= alreadySpoken + 3 {
            func isBoundary(_ k: Int) -> Bool { boundaries.contains(words[k].lowercased().trimmingCharacters(in: .punctuationCharacters)) }
            for i in stride(from: upper, through: alreadySpoken + 3, by: -1) where isBoundary(i) {
                var cut = i
                while cut - 1 >= alreadySpoken + 3, isBoundary(cut - 1) { cut -= 1 }   // "and then": cut before the first of them
                return cut
            }
        }
        return limit - alreadySpoken >= fallbackWords ? limit : nil
    }

    /// Words that did not change between two consecutive partial results; the last word is always treated as stable
    /// enough once the text has grown (engines mostly revise the newest word, and speech is only started after a pause in edits).
    static func stableCount(previous: [String], current: [String]) -> Int {
        var n = 0
        while n < previous.count, n < current.count, previous[n] == current[n] { n += 1 }
        return max(n, current.count - 1)
    }
}

/// Reads translated lines aloud with the system voices (AVSpeechSynthesizer): starts in well under 100 ms and needs no network.
/// SnapReply's own audio is excluded from the system-audio capture, so the voice is never transcribed again.
@MainActor
final class SpeechOutput: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechOutput()
    nonisolated static let enabledKey = "meetingSpeakTranslation"
    /// Speak phrase by phrase while people are still talking (simultaneous-interpreter style) instead of whole sentences.
    nonisolated static let earlyKey = "meetingSpeakEarly"
    nonisolated static var early: Bool { UserDefaults.standard.object(forKey: earlyKey) == nil ? true : UserDefaults.standard.bool(forKey: earlyKey) }
    nonisolated static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    private let synth = AVSpeechSynthesizer()
    private var queue = SpeechQueue()
    private var language = "en-US"
    private var speaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    /// BCP-47 tag for an OutputLanguage code.
    nonisolated static func bcp47(for code: String) -> String {
        switch code {
        case "vi": return "vi-VN"
        case "en": return "en-US"
        case "ja": return "ja-JP"
        case "ko": return "ko-KR"
        case "zh-Hans": return "zh-CN"
        case "zh-Hant": return "zh-TW"
        case "fr": return "fr-FR"
        case "de": return "de-DE"
        case "es": return "es-ES"
        case "pt": return "pt-BR"
        case "it": return "it-IT"
        case "nl": return "nl-NL"
        case "ru": return "ru-RU"
        case "tr": return "tr-TR"
        case "pl": return "pl-PL"
        case "th": return "th-TH"
        case "id": return "id-ID"
        case "hi": return "hi-IN"
        case "ar": return "ar-SA"
        default: return "en-US"
        }
    }

    nonisolated static func hasVoice(for code: String) -> Bool {
        AVSpeechSynthesisVoice(language: bcp47(for: code)) != nil
    }

    func enqueue(_ text: String, order: Double, languageCode: String) {
        guard Self.enabled else { return }
        let tag = Self.bcp47(for: languageCode)
        if tag != language { language = tag; stop() }      // language switched: drop what is queued in the old one
        queue.push(order: order, text: text)
        next()
    }

    func stop() {
        queue.clear()
        speaking = false
        synth.stopSpeaking(at: .immediate)
    }

    private func next() {
        guard !speaking, let item = queue.pop() else { return }
        let u = AVSpeechUtterance(string: item.text)
        u.voice = AVSpeechSynthesisVoice(language: language)
        u.rate = SpeechQueue.rate(pending: queue.count)
        u.volume = SpeechQueue.volume
        u.preUtteranceDelay = 0
        u.postUtteranceDelay = 0
        speaking = true
        synth.speak(u)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = false; self.next() }
    }
}
