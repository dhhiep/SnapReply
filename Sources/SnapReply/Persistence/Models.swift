import Foundation
import SwiftData

enum MessageKind: String, Codable {
    case capture   // a screenshot + the AI's gist of it
    case reply     // my idea + the generated English options
    case chatUser       // a normal chat message from me
    case chatAssistant  // the AI's answer in the chat
    case summary        // generated thread summary (content)
    case polish         // "/polish": my English text, the polished version (options[0]) and notes
    case scout          // "/scout": question (idea), answer (content), folders searched (notes)
}

@Model
final class ChatThread {
    @Attribute(.unique) var id: UUID
    var title: String
    var titleIsUserSet: Bool
    var createdAt: Date
    var updatedAt: Date
    var archived: Bool
    var scoutFolders: [String] = []      // code folders /scout may read (read-only), chosen from the Settings list
    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.thread) var messages: [ChatMessage] = []

    init(title: String) {
        self.id = UUID()
        self.title = title
        self.titleIsUserSet = false
        self.createdAt = Date()
        self.updatedAt = Date()
        self.archived = false
    }

    var sortedMessages: [ChatMessage] { messages.sorted { $0.createdAt < $1.createdAt } }
}

@Model
final class ChatMessage {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var createdAt: Date
    var thread: ChatThread?

    // capture
    var imageFile: String?          // relative to the images directory
    var ocrText: String = ""
    var explanation: String = ""    // "Ý chính" / translation text
    var notes: [String] = []

    var pinned: Bool = false        // always kept in the AI context, even when the thread is long

    // chat
    var content: String = ""
    var viaLabel: String = ""       // e.g. "Claude Code · sonnet" (assistant chat + replies)

    // reply
    var idea: String = ""
    var options: [ReplyOption] = []
    var chosenIndex: Int = -1
    var sent: Bool = false

    init(kind: MessageKind) {
        self.id = UUID()
        self.kindRaw = kind.rawValue
        self.createdAt = Date()
    }

    var kind: MessageKind { MessageKind(rawValue: kindRaw) ?? .capture }
}


// MARK: Live transcription sessions (system audio -> transcript -> translation)

@Model
final class TranscriptSession {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var sourceLanguage: String = "auto"   // OutputLanguage code, or "auto" (OpenAI engine only)
    var totalSeconds: Double = 0          // audio recorded so far; the next recording continues from here
    var summary: String = ""
    var summaryVia: String = ""
    var summaryFromAt: Double = 0         // screen-clear cut-off (Unix time) the summary was made with; 0 = whole session
    var summaryFromOffset: Double = 0     // the summary covers the transcript from this offset (s) on; 0 = whole session
    var targetLanguage: String = ""       // translate-to language code; "" = follow the explain language from Settings
    @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.session) var segments: [TranscriptSegment] = []

    init(title: String) {
        self.id = UUID()
        self.title = title
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    /// Lines in the order they were recorded. Arrival order is the truth: the audio offset can restart lower after an
    /// interrupted recording, which used to slot new lines into the middle of the list.
    var sortedSegments: [TranscriptSegment] {
        segments.sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.startOffset < $1.startOffset }
    }

    /// Where the next recording of this session continues from: never earlier than the last line already stored,
    /// even if the saved total was lost because a previous recording was cut short.
    var resumeOffset: Double { max(totalSeconds, segments.map(\.endOffset).max() ?? 0) }

    /// Language translations are written in.
    var target: OutputLanguage {
        targetLanguage.isEmpty ? OutputLanguage.explain : OutputLanguage.named(targetLanguage, fallback: OutputLanguage.explain)
    }
}

@Model
final class TranscriptSegment {
    @Attribute(.unique) var id: UUID
    var session: TranscriptSession?
    var startOffset: Double               // seconds from the start of the session
    var endOffset: Double
    var original: String
    var translation: String = ""
    var translationLanguage: String = ""  // OutputLanguage code the translation is in
    var translateFailed: Bool = false
    var createdAt: Date = Date()          // when the line reached the list (the screen-clear cut-off compares against this)

    init(start: Double, end: Double, original: String) {
        self.id = UUID()
        self.startOffset = start
        self.endOffset = end
        self.original = original
    }
}
