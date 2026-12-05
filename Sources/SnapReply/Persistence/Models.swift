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
