import Foundation

enum ReplyLength: String, CaseIterable { case short, medium }
enum ReplyTone: String, CaseIterable { case gentle, casual, formal }

/// How drafted English replies should read. Edited in Settings → Reply style.
struct ReplyStyle: Equatable {
    static let optionCountKey = "replyOptionCount"
    static let lengthKey = "replyLength"
    static let toneKey = "replyTone"
    static let noteKey = "replyStyleNote"

    var optionCount: Int = 2
    var length: ReplyLength = .short
    var tone: ReplyTone = .gentle
    var note: String = ""

    static var current: ReplyStyle {
        let d = UserDefaults.standard
        var s = ReplyStyle()
        if d.object(forKey: optionCountKey) != nil { s.optionCount = min(max(d.integer(forKey: optionCountKey), 1), 3) }
        s.length = ReplyLength(rawValue: d.string(forKey: lengthKey) ?? "") ?? .short
        s.tone = ReplyTone(rawValue: d.string(forKey: toneKey) ?? "") ?? .gentle
        s.note = (d.string(forKey: noteKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }
}
