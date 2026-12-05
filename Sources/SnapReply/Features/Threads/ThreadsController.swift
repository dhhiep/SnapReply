import AppKit
import SwiftData
import SwiftUI

/// Everything a Quick Reply session produced, handed over when it is converted to a thread.
struct QuickReplySnapshot {
    var imageURL: URL?
    var ocrText: String
    var translation: String
    var notes: [String]
    var translationDone: Bool          // false → the thread re-runs the gist itself
    var chat: [DiscussTurn]
    var idea: String
    var options: [ReplyOption]
    var copiedIndex: Int?
    var draftVia: String
}

/// App-level logic for threads: ingest captures, stream the gist, draft replies with thread context.
@MainActor
final class ThreadsController: ObservableObject {
    static let shared = ThreadsController()

    /// Streaming/failed state of a capture message's gist (removed once it is saved on the model).
    struct Live {
        var state: LoadState = .loading
        var explanation = ""
        var notes: [String] = []
    }

    @Published var live: [UUID: Live] = [:]               // capture message id
    @Published var draftState: [UUID: LoadState] = [:]    // thread id
    @Published var selectedThreadID: UUID?
    @Published var scouting: Set<UUID> = []                 // thread ids with a running /scout (can be stopped)
    private var scoutTasks: [UUID: Task<Void, Never>] = [:]

    /// Set by AppDelegate: start a (normal or scroll) capture that is added to this thread.
    var onCaptureRequest: ((ChatThread, _ scroll: Bool) -> Void)?

    var storeOverride: ThreadStore?       // tests inject an in-memory store; production uses the shared one
    private var store: ThreadStore { storeOverride ?? .shared }
    private var ocrTasks: [UUID: Task<String, Never>] = [:]
    private var explainTasks: [UUID: Task<Void, Never>] = [:]

    // MARK: Quick Reply → thread

    /// Turns a Quick Reply session into a thread (new, or appended to an existing one), keeping the order:
    /// capture → discussion → reply.
    @discardableResult
    func importQuickReply(_ snap: QuickReplySnapshot, into existing: ChatThread?) -> ChatThread {
        let thread = existing ?? store.createThread()
        var clock = Date()
        func stamp() -> Date { clock = clock.addingTimeInterval(0.001); return clock }

        var captureMsg: ChatMessage?
        if let url = snap.imageURL {
            let m = ChatMessage(kind: .capture)
            store.context.insert(m)
            m.thread = thread
            m.createdAt = stamp()
            m.imageFile = store.storeImage(url, threadID: thread.id)
            m.ocrText = snap.ocrText
            if snap.translationDone { m.explanation = snap.translation; m.notes = snap.notes }
            captureMsg = m
        }
        for turn in snap.chat {
            let m = ChatMessage(kind: turn.role == .me ? .chatUser : .chatAssistant)
            store.context.insert(m)
            m.thread = thread
            m.createdAt = stamp()
            m.content = turn.text
            m.viaLabel = turn.via
        }
        if !snap.options.isEmpty {
            let m = ChatMessage(kind: .reply)
            store.context.insert(m)
            m.thread = thread
            m.createdAt = stamp()
            m.idea = snap.idea
            m.options = snap.options
            m.viaLabel = snap.draftVia
            m.sent = snap.copiedIndex != nil          // copying counts as sent, like inside a thread
            m.chosenIndex = snap.copiedIndex ?? -1
        }
        thread.updatedAt = Date()
        store.save()
        selectedThreadID = thread.id

        if let m = captureMsg {
            if snap.translationDone { Task { await self.autoTitle(thread, from: m) } }
            else { runExplain(m) }
        }
        return thread
    }

    // MARK: Capture → explain

    func ingest(imageURL: URL, into thread: ChatThread) {
        let msg = ChatMessage(kind: .capture)
        store.context.insert(msg)
        msg.thread = thread
        msg.imageFile = store.storeImage(imageURL, threadID: thread.id)
        thread.updatedAt = Date()
        store.save()
        selectedThreadID = thread.id
        runExplain(msg)
    }

    func runExplain(_ msg: ChatMessage) {
        let id = msg.id
        guard let url = store.imageURL(msg.imageFile) else {
            live[id] = Live(state: .failed(tr("Không tìm thấy ảnh.", "Image not found.")))
            return
        }
        explainTasks[id]?.cancel()
        live[id] = Live()
        ocrTasks[id] = Task { @MainActor in
            let text = await OCRService.recognize(url)
            if msg.modelContext != nil { msg.ocrText = text; self.store.save() }
            return text
        }
        explainTasks[id] = Task { [weak self] in
            guard let self else { return }
            do {
                var jpegs: [Data] = []
                var ocr = ""
                if AppSettings.sendImage { jpegs = ImagePrep.jpegTiles(from: url) }
                else { ocr = await self.ocrTasks[id]?.value ?? "" }
                var raw = ""
                for try await delta in OpenAIClient().translateStream(jpegs: jpegs, ocrText: ocr) {
                    raw += delta
                    let p = TranslationParse(raw: raw)
                    self.live[id]?.explanation = p.body
                    self.live[id]?.notes = p.notes
                }
                guard msg.modelContext != nil else { self.live[id] = nil; return }
                let p = TranslationParse(raw: raw)
                msg.explanation = p.body
                msg.notes = p.notes
                self.store.save()
                self.live[id] = nil
                if let thread = msg.thread { await self.autoTitle(thread, from: msg) }
            } catch {
                if Task.isCancelled { return }
                self.live[id]?.state = .failed(error.localizedDescription)
            }
        }
    }

    /// AI names a new thread from its first capture; never overrides a name the user typed.
    private func autoTitle(_ thread: ChatThread, from msg: ChatMessage) async {
        guard !thread.titleIsUserSet,
              thread.messages.filter({ $0.kind == .capture }).count == 1 else { return }
        let source = msg.explanation.isEmpty ? msg.ocrText : msg.explanation
        guard !source.isEmpty, let title = try? await OpenAIClient().generateTitle(from: source) else { return }
        guard !thread.titleIsUserSet, thread.modelContext != nil else { return }
        thread.title = title
        store.save()
    }

    /// Thread context for the AI: pinned messages always, then as much recent history as fits.
    private func context(for thread: ChatThread, excluding: Set<UUID> = [], budget: Int = ThreadContextBuilder.defaultBudget) -> String? {
        ThreadContextBuilder.build(ThreadContextBuilder.items(from: thread.messages, excluding: excluding),
                                   budget: budget,
                                   pinned: ThreadContextBuilder.pinnedLines(from: thread.messages, excluding: excluding))
    }

    // MARK: Composer: normal chat, or "/draft <idea>", "/polish <english>"

    /// Entry point for the thread composer.
    func send(_ raw: String, in thread: ChatThread) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let lower = text.lowercased()
        if lower == "/draft" || lower.hasPrefix("/draft ") || lower.hasPrefix("/draft\n") {
            let idea = String(text.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            if idea.isEmpty {
                draftState[thread.id] = .failed(tr("Gõ “/draft <ý của bạn>” để soạn trả lời.", "Type “/draft <your idea>” to draft a reply."))
            } else {
                submitIdea(idea, in: thread)
            }
        } else if lower == "/polish" || lower.hasPrefix("/polish ") || lower.hasPrefix("/polish\n") {
            let body = String(text.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                draftState[thread.id] = .failed(tr("Gõ “/polish <câu tiếng Anh của bạn>” để sửa cho tự nhiên.", "Type “/polish <your English text>” to improve it."))
            } else {
                polish(body, in: thread)
            }
        } else if lower == "/scout" || lower.hasPrefix("/scout ") || lower.hasPrefix("/scout\n") {
            let q = String(text.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty {
                draftState[thread.id] = .failed(tr("Gõ “/scout <câu hỏi về code>”, ví dụ “/scout refund xử lý ở đâu?”.", "Type “/scout <question about the code>”, e.g. “/scout where is refund handled?”."))
            } else {
                scout(q, in: thread)
            }
        } else {
            sendChat(text, in: thread)
        }
    }

    private func sendChat(_ text: String, in thread: ChatThread) {
        let tid = thread.id
        guard draftState[tid] != .loading else { return }
        let sel = ProviderSelection.current
        let user = ChatMessage(kind: .chatUser)
        store.context.insert(user)
        user.thread = thread
        user.content = text
        thread.updatedAt = Date()
        store.save()
        draftState[tid] = .loading

        let latestCapture = thread.sortedMessages.last(where: { $0.kind == .capture })
        let history = context(for: thread, excluding: [user.id])
        let ocr = String((latestCapture?.ocrText ?? "").prefix(3000))
        var prompt = ""
        if let history { prompt += "Conversation so far (oldest first):\n\(history)\n\n" }
        if !ocr.isEmpty { prompt += "OCR text of the latest capture:\n\(ocr)\n\n" }
        prompt += "My message:\n\(text)"

        Task {
            do {
                let answer = try await LLMRouter.chat(sel, system: PromptLibrary.chatSystem, prompt: prompt)
                guard thread.modelContext != nil else { return }
                let reply = ChatMessage(kind: .chatAssistant)
                self.store.context.insert(reply)
                reply.thread = thread
                reply.content = answer
                reply.viaLabel = sel.label
                thread.updatedAt = Date()
                self.store.save()
                self.draftState[tid] = .done
            } catch {
                self.draftState[tid] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Draft

    func submitIdea(_ idea: String, in thread: ChatThread) {
        let text = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        let tid = thread.id
        guard !text.isEmpty, draftState[tid] != .loading else { return }
        guard let capture = thread.sortedMessages.last(where: { $0.kind == .capture }) else {
            draftState[tid] = .failed(tr("Thread chưa có ảnh chụp. Bấm “Chụp thêm” trước.", "This thread has no capture yet. Use “Capture” first."))
            return
        }
        let sel = ProviderSelection.current
        draftState[tid] = .loading
        let capID = capture.id
        Task {
            do {
                let ocr = await self.ocrTasks[capID]?.value ?? capture.ocrText
                let context = self.context(for: thread, excluding: [capID])
                let options = try await LLMRouter.draft(sel, ocrText: ocr, imageURL: self.store.imageURL(capture.imageFile), idea: text, context: context)
                guard thread.modelContext != nil else { return }
                let reply = ChatMessage(kind: .reply)
                self.store.context.insert(reply)
                reply.thread = thread
                reply.idea = text
                reply.options = options
                reply.viaLabel = sel.label
                self.copy(reply, 0)           // like Quick Reply: option 1 is copied (and marked sent) right away
                self.draftState[tid] = .done
            } catch {
                self.draftState[tid] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Scout (read-only code investigation)

    func scout(_ question: String, in thread: ChatThread) {
        let tid = thread.id
        guard draftState[tid] != .loading else { return }
        let folders = thread.scoutFolders.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        guard !folders.isEmpty else {
            draftState[tid] = .failed(tr("Thread chưa gắn thư mục code. Dùng nút 📁 Scout ở đầu thread.", "No code folder attached to this thread. Use the 📁 Scout button at the top."))
            return
        }
        guard let sel = ScoutRunner.provider(for: ProviderSelection.current) else {
            draftState[tid] = .failed(tr("Scout cần Claude Code hoặc Codex (chưa cài cái nào).", "Scout needs Claude Code or Codex (neither is installed)."))
            return
        }
        let latestCapture = thread.sortedMessages.last(where: { $0.kind == .capture })
        var prompt = ""
        if let ctx = context(for: thread, budget: 5000) { prompt += "Conversation context (oldest first):\n\(ctx)\n\n" }
        let ocr = String((latestCapture?.ocrText ?? "").prefix(2000))
        if !ocr.isEmpty { prompt += "OCR text of the latest capture:\n\(ocr)\n\n" }
        prompt += "Code folders: " + folders.map(\.path).joined(separator: ", ") + "\n\nQuestion to investigate:\n\(question)"

        draftState[tid] = .loading
        scouting.insert(tid)
        scoutTasks[tid] = Task {
            defer { self.scouting.remove(tid); self.scoutTasks[tid] = nil }
            do {
                let answer = try await ScoutRunner.run(sel, folders: folders, prompt: prompt)
                if Task.isCancelled { self.draftState[tid] = nil; return }
                guard thread.modelContext != nil else { return }
                guard !answer.isEmpty else { throw LLMError.badOutput }
                let m = ChatMessage(kind: .scout)
                self.store.context.insert(m)
                m.thread = thread
                m.idea = question
                m.content = answer
                m.notes = folders.map(\.lastPathComponent)
                m.viaLabel = sel.label
                thread.updatedAt = Date()
                self.store.save()
                self.draftState[tid] = .done
            } catch {
                if Task.isCancelled { self.draftState[tid] = nil; return }
                self.draftState[tid] = .failed(error.localizedDescription)
            }
        }
    }

    func stopScout(_ thread: ChatThread) {
        scoutTasks[thread.id]?.cancel()
    }

    // MARK: Scout folders per thread

    func setScoutFolder(_ path: String, attached: Bool, on thread: ChatThread) {
        var list = thread.scoutFolders
        if attached { if !list.contains(path) { list.append(path) } } else { list.removeAll { $0 == path } }
        thread.scoutFolders = list
        store.save()
    }

    // MARK: Summary

    func summarize(_ thread: ChatThread) {
        let tid = thread.id
        guard draftState[tid] != .loading else { return }
        guard thread.messages.contains(where: { $0.kind != .summary && $0.kind != .polish }) else {
            draftState[tid] = .failed(tr("Thread chưa có gì để tóm tắt.", "Nothing to summarize yet."))
            return
        }
        let sel = ProviderSelection.current
        let ctx = context(for: thread, budget: 12000) ?? ""
        draftState[tid] = .loading
        Task {
            do {
                let text = try await LLMRouter.chat(sel, system: PromptLibrary.summarySystem,
                                                    prompt: "Thread so far (oldest first):\n\(ctx)\n\nWrite the summary now.")
                guard thread.modelContext != nil else { return }
                let m = ChatMessage(kind: .summary)
                self.store.context.insert(m)
                m.thread = thread
                m.content = text
                m.viaLabel = sel.label
                thread.updatedAt = Date()
                self.store.save()
                self.draftState[tid] = .done
            } catch {
                self.draftState[tid] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Polish my English

    private func polish(_ text: String, in thread: ChatThread) {
        let tid = thread.id
        guard draftState[tid] != .loading else { return }
        let sel = ProviderSelection.current
        let ctx = context(for: thread, budget: 3000)
        draftState[tid] = .loading
        Task {
            do {
                let r = try await LLMRouter.polish(sel, text: text, context: ctx)
                guard thread.modelContext != nil else { return }
                let m = ChatMessage(kind: .polish)
                self.store.context.insert(m)
                m.thread = thread
                m.idea = text
                m.options = [ReplyOption(textEn: r.polished, backTranslationVi: r.backTranslationVi)]
                m.notes = r.notes
                m.viaLabel = sel.label
                thread.updatedAt = Date()
                self.store.save()
                self.draftState[tid] = .done
            } catch {
                self.draftState[tid] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Rewrite an option ("shorter", "more polite", custom)

    /// Adds a new option made from `reply.options[index]`, copies it and marks it as the sent reply.
    func rewrite(_ reply: ChatMessage, index: Int, instruction: String) {
        guard reply.options.indices.contains(index), let thread = reply.thread else { return }
        let tid = thread.id
        guard draftState[tid] != .loading else { return }
        let sel = ProviderSelection.current
        let ctx = context(for: thread, budget: 4000)
        let current = reply.options[index].textEn
        draftState[tid] = .loading
        Task {
            do {
                let opt = try await LLMRouter.rewrite(sel, current: current, instruction: instruction, context: ctx)
                guard reply.modelContext != nil else { return }
                reply.options = reply.options + [opt]
                self.copy(reply, reply.options.count - 1)
                self.draftState[tid] = .done
            } catch {
                self.draftState[tid] = .failed(error.localizedDescription)
            }
        }
    }

    func togglePin(_ m: ChatMessage) {
        m.pinned.toggle()
        store.save()
    }

    // MARK: Copy / sent

    /// Copies an option and marks it as the reply I sent.
    func copy(_ reply: ChatMessage, _ index: Int) {
        guard reply.options.indices.contains(index) else { return }
        ClipboardService.copy(reply.options[index].textEn)
        reply.chosenIndex = index
        reply.sent = true
        reply.thread?.updatedAt = Date()
        store.save()
    }

    func toggleSent(_ reply: ChatMessage) {
        reply.sent.toggle()
        store.save()
    }

    // MARK: Thread management

    func delete(_ thread: ChatThread) {
        for m in thread.messages {
            explainTasks[m.id]?.cancel(); explainTasks[m.id] = nil
            ocrTasks[m.id] = nil
            live[m.id] = nil
        }
        draftState[thread.id] = nil
        if selectedThreadID == thread.id { selectedThreadID = nil }
        store.delete(thread)
    }

    func thread(withID id: UUID?) -> ChatThread? {
        guard let id else { return nil }
        return try? store.context.fetch(FetchDescriptor<ChatThread>(predicate: #Predicate { $0.id == id })).first
    }
}
