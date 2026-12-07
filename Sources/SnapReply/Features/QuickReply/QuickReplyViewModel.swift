import AppKit
import SwiftUI

enum LoadState: Equatable {
    case idle, loading, done
    case failed(String)
}

enum QuickTab { case discuss, reply }

/// One turn of the temporary discussion about the captured message.
struct DiscussTurn: Identifiable, Equatable {
    enum Role { case me, assistant }
    let id = UUID()
    let role: Role
    let text: String
    var via = ""
}

/// State + flow for one Quick Reply session (stateless; results go to Recent only).
@MainActor
final class QuickReplyViewModel: ObservableObject {
    @Published var translateState: LoadState = .idle
    @Published var translation = ""
    @Published var mode: ExplainMode = AppSettings.explainMode    // Gist or full translation, switchable per capture
    private var modeCache: [ExplainMode: (text: String, notes: [String])] = [:]
    @Published var notes: [String] = []

    // Reply tab
    @Published var idea = ""
    @Published var draftState: LoadState = .idle
    @Published var options: [ReplyOption] = []
    @Published var copiedIndex: Int?
    @Published var rewriteState: LoadState = .idle
    @Published var polishNotes: [String] = []

    // Discuss tab
    @Published var tab: QuickTab = .reply
    @Published var chat: [DiscussTurn] = []
    @Published var chatInput = ""
    @Published var chatState: LoadState = .idle

    var onClose: (() -> Void)?
    var onConverted: ((ChatThread) -> Void)?
    private var draftVia = ""

    private var imageURL: URL?
    private var ocrTask: Task<String, Never>?
    private var translateTask: Task<Void, Never>?
    private var draftTask: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?
    private var extraContext: String?      // discussion fed back into a re-translation

    // MARK: Start

    /// Starts OCR + translation right away, while the user is still typing.
    func begin(imageURL: URL) {
        self.imageURL = imageURL
        mode = AppSettings.explainMode
        modeCache = [:]
        ocrTask = Task { await OCRService.recognize(imageURL) }
        startTranslate()
    }

    /// Show a stored result without calling the network.
    func restore(_ e: RecentEntry) {
        translateState = .done
        translation = e.translation
        notes = e.notes
        idea = e.idea
        options = e.options
        imageURL = RecentStore.shared.imageURL(for: e)
        draftState = e.options.isEmpty ? .idle : .done
    }

    /// The language menu changed: re-read the capture in the new explain language.
    func languageChanged(explainChanged: Bool) {
        guard explainChanged, imageURL != nil, translateState != .idle else { return }
        modeCache = [:]
        startTranslate()
    }

    /// Switches between the short gist and the full translation. The choice becomes the default for next captures;
    /// a result already fetched for the other mode is shown instantly.
    func setMode(_ new: ExplainMode) {
        guard new != mode else { return }
        if translateState == .done { modeCache[mode] = (translation, notes) }
        mode = new
        UserDefaults.standard.set(new.rawValue, forKey: AppSettings.explainModeKey)
        guard imageURL != nil else { return }
        if let hit = modeCache[new] {
            translateTask?.cancel()
            translation = hit.text
            notes = hit.notes
            translateState = .done
        } else {
            startTranslate()
        }
    }

    func startTranslate() {
        guard let imageURL else { return }
        translateTask?.cancel()
        translateState = .loading
        translation = ""
        notes = []
        let extra = extraContext
        let mode = self.mode
        translateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let client = OpenAIClient()
                var jpegs: [Data] = []
                var ocr = ""
                if AppSettings.sendImage {
                    jpegs = ImagePrep.jpegTiles(from: imageURL)
                } else {
                    ocr = await self.ocrTask?.value ?? ""
                }
                var raw = ""
                for try await delta in client.translateStream(jpegs: jpegs, ocrText: ocr, extraContext: extra, mode: mode) {
                    raw += delta
                    let p = TranslationParse(raw: raw)
                    self.translation = p.body
                    self.notes = p.notes
                }
                guard self.mode == mode else { return }
                self.modeCache[mode] = (self.translation, self.notes)
                self.translateState = .done
            } catch {
                if Task.isCancelled { return }
                self.translateState = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Discuss tab

    /// What the user and the AI have said so far, as context for translation and drafts.
    private var discussionItems: [ContextItem] {
        chat.map { $0.role == .me ? .note($0.text) : .assistant(String($0.text.prefix(600))) }
    }

    var hasDiscussion: Bool { chat.contains { $0.role == .me } }

    func sendChat() {
        let text = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, chatState != .loading else { return }
        chatInput = ""
        chat.append(DiscussTurn(role: .me, text: text))
        chatState = .loading
        let sel = ProviderSelection.current
        let history = ThreadContextBuilder.build(Array(discussionItems.dropLast()))   // everything before this message
        let shown = translation
        chatTask?.cancel()
        chatTask = Task { [weak self] in
            guard let self else { return }
            do {
                let ocr = String((await self.ocrTask?.value ?? "").prefix(3000))
                var prompt = ""
                if !ocr.isEmpty { prompt += "OCR text of the capture:\n\(ocr)\n\n" }
                if !shown.isEmpty { prompt += "Gist/translation the app showed:\n\(shown)\n\n" }
                if let history { prompt += "Our discussion so far:\n\(history)\n\n" }
                prompt += "My message:\n\(text)"
                let answer = try await LLMRouter.chat(sel, system: PromptLibrary.discussSystem, prompt: prompt)
                self.chat.append(DiscussTurn(role: .assistant, text: answer, via: sel.label))
                self.chatState = .done
            } catch {
                if Task.isCancelled { return }
                self.chatState = .failed(error.localizedDescription)
            }
        }
    }

    /// Re-runs the gist/translation with everything the user explained in the discussion.
    func retranslateWithContext() {
        let items = discussionItems
        extraContext = ThreadContextBuilder.build(items)
        modeCache = [:]
        startTranslate()
    }

    // MARK: Reply tab

    func submitIdea() {
        let text = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, draftState != .loading, let imageURL else { return }
        draftTask?.cancel()
        draftState = .loading
        options = []
        copiedIndex = nil
        polishNotes = []
        rewriteState = .idle
        let sel = ProviderSelection.current
        let context = ThreadContextBuilder.build(discussionItems)
        let lower = text.lowercased()
        if lower == "/polish" || lower.hasPrefix("/polish ") {
            runPolish(String(text.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines), sel: sel, context: context)
            return
        }
        draftTask = Task { [weak self] in
            guard let self else { return }
            do {
                let ocr = await self.ocrTask?.value ?? ""
                let result = try await LLMRouter.draft(sel, ocrText: ocr, imageURL: imageURL, idea: text, context: context)
                self.options = result
                self.draftVia = sel.label
                self.draftState = .done
                self.copy(0)
                self.saveRecent()
            } catch {
                if Task.isCancelled { return }
                self.draftState = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: "/polish <English>" and rewriting an option

    private func runPolish(_ english: String, sel: ProviderSelection, context: String?) {
        guard !english.isEmpty else {
            draftState = .failed(tr("Gõ “/polish <câu tiếng Anh của bạn>” để sửa cho tự nhiên.", "Type “/polish <your English text>” to improve it."))
            return
        }
        draftTask = Task { [weak self] in
            guard let self else { return }
            do {
                let r = try await LLMRouter.polish(sel, text: english, context: context)
                self.options = [ReplyOption(textEn: r.polished, backTranslationVi: r.backTranslationVi)]
                self.polishNotes = r.notes
                self.draftVia = sel.label
                self.draftState = .done
                self.copy(0)
                self.saveRecent()
            } catch {
                if Task.isCancelled { return }
                self.draftState = .failed(error.localizedDescription)
            }
        }
    }

    /// Adds a rewritten version of an option ("shorter", "more polite", custom…), copies it.
    func rewrite(_ index: Int, instruction: String) {
        guard options.indices.contains(index), rewriteState != .loading else { return }
        let current = options[index].textEn
        let sel = ProviderSelection.current
        let context = ThreadContextBuilder.build(discussionItems)
        rewriteState = .loading
        Task { [weak self] in
            guard let self else { return }
            do {
                let opt = try await LLMRouter.rewrite(sel, current: current, instruction: instruction, context: context)
                self.options.append(opt)
                self.copy(self.options.count - 1)
                self.rewriteState = .done
            } catch {
                self.rewriteState = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Convert to thread

    var canConvert: Bool { draftState != .loading && chatState != .loading }

    /// Moves this whole session (capture, gist, discussion, reply) into a thread and opens it.
    func convertToThread(_ target: ChatThread?) {
        guard canConvert else { return }
        Task { [weak self] in
            guard let self else { return }
            let ocr = await self.ocrTask?.value ?? ""
            let snap = QuickReplySnapshot(
                imageURL: self.imageURL, ocrText: ocr, translation: self.translation, notes: self.notes,
                translationDone: self.translateState == .done && !self.translation.isEmpty,
                chat: self.chat, idea: self.idea, options: self.options,
                copiedIndex: self.copiedIndex, draftVia: self.draftVia)
            self.translateTask?.cancel()          // an unfinished gist is re-run inside the thread
            let thread = ThreadsController.shared.importQuickReply(snap, into: target)
            self.onConverted?(thread)
            self.close()
        }
    }

    func copy(_ index: Int) {
        guard options.indices.contains(index) else { return }
        ClipboardService.copy(options[index].textEn)
        copiedIndex = index
    }

    private func saveRecent() {
        let entry = RecentEntry(
            id: UUID(), date: Date(), translation: translation, notes: notes,
            idea: idea, options: options, imageFile: nil
        )
        RecentStore.shared.add(entry, imageURL: imageURL)
    }

    func close() {
        translateTask?.cancel()
        draftTask?.cancel()
        chatTask?.cancel()
        onClose?()
    }
}
