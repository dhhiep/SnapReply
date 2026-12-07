import AppKit
import Foundation
import SwiftData

/// Runs live transcription sessions: system audio -> engine -> segments -> per-segment translation; also summaries.
@MainActor
final class MeetingsController: ObservableObject {
    static let shared = MeetingsController()

    enum Phase: Equatable { case idle, starting, recording, stopping }
    enum SummaryState: Equatable { case idle, loading, failed(String) }

    @Published var selectedID: UUID?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var recordingID: UUID?
    @Published var errorText: String?
    @Published private(set) var appleStatus: AppleTranslationStatus = .notApplicable
    @Published private(set) var summaryState: [UUID: SummaryState] = [:]
    /// Screen-only clear: lines that reached the list before this moment are hidden (and left out of summaries). Nothing is deleted.
    @Published private(set) var viewFrom: [UUID: Date] = [:]

    private let store = ThreadStore.shared
    private var capture: SystemAudioCapture?
    private var engine: TranscriptionEngine?
    private var baseOffset: Double = 0                         // session.totalSeconds when this recording began
    private var sampleCount = 0
    private var tick: Timer?
    /// Fast-changing display state lives in its own objects so that only the views that show it redraw
    /// (a partial result arrives ~8 times a second; redrawing every transcript row for each would freeze the window).
    let live = LiveState()
    private var rowStates: [UUID: RowState] = [:]
    private var translating: Set<UUID> = []                  // segment ids queued or being translated

    func rowState(_ id: UUID) -> RowState {
        if let s = rowStates[id] { return s }
        let s = RowState()
        rowStates[id] = s
        return s
    }

    private var elapsed: Double { get { live.elapsed } set { live.elapsed = newValue } }
    private var liveTranslation: String { get { live.translation } set { live.translation = newValue } }
    private var livePartials: [String: String] { get { live.partials } set { live.partials = newValue } }

    private var tickCount = 0
    private var liveSource = ""                  // text liveTranslation belongs to
    private var liveTask: Task<Void, Never>?
    private var livePending: String?
    private var pendingPartials: [String: String] = [:]
    private var partialFlushScheduled = false
    private var queue: [TranscriptSegment] = []
    private var running = 0
    // early speech: phrases of the sentence still being spoken, translated one by one and read at once
    private var spokenWords = 0
    private var lastPartialText = ""
    private var lastPartialStable = 0
    private var phraseQueue: [(seq: Double, text: String)] = []
    private var phraseSeq = 0.0
    private var phraseRunning = false
    private var recentPhrases: [String] = []
    private var liveIsApple = false          // the live line came from Apple, so it must not replace the final OpenAI translation
    private static let maxParallelTranslations = 3

    var isRecording: Bool { phase == .recording }

#if DEBUG
    /// Lets UI tests show a session as "being recorded" without real audio.
    func debugSetRecording(_ id: UUID?) {
        recordingID = id
        phase = id == nil ? .idle : .recording
    }
#endif

    // MARK: Sessions

    @discardableResult
    func createSession(title: String) -> TranscriptSession {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = TranscriptSession(title: name.isEmpty ? defaultTitle() : name)
        let saved = UserDefaults.standard.string(forKey: Self.sourceLanguageKey)
        s.sourceLanguage = saved ?? "auto"
        store.context.insert(s)
        store.save()
        selectedID = s.id
        return s
    }

    static let sourceLanguageKey = "meetingSourceLanguage"

    private func defaultTitle() -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm"
        return tr("Phiên ", "Session ") + f.string(from: Date())
    }

    func session(withID id: UUID?) -> TranscriptSession? {
        guard let id else { return nil }
        var d = FetchDescriptor<TranscriptSession>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? store.context.fetch(d).first
    }

    func delete(_ session: TranscriptSession) {
        guard recordingID != session.id else { return }
        if selectedID == session.id { selectedID = nil }
        store.context.delete(session)
        store.save()
    }

    // MARK: Screen-only clear

    /// Clears the screen for now: lines already in the list are hidden, lines that arrive later show up as usual.
    /// The full conversation stays saved and exportable. Works while recording or not.
    func clearScreen(_ session: TranscriptSession) { viewFrom[session.id] = Date() }

    func showFull(_ session: TranscriptSession) { viewFrom.removeValue(forKey: session.id) }

    /// Drops the stored summary text (the transcript is untouched). Used by the summary popup's Clear.
    func clearSummary(_ session: TranscriptSession) {
        session.summary = ""
        session.summaryVia = ""
        session.summaryFromOffset = 0
        session.summaryFromAt = 0
        summaryState[session.id] = .idle
        store.save()
    }

    func visibleSegments(_ session: TranscriptSession) -> [TranscriptSegment] {
        guard let cut = viewFrom[session.id] else { return session.sortedSegments }
        return session.sortedSegments.filter { $0.createdAt > cut }
    }

    /// Removes the transcript, translation, summary and recorded time; the session itself stays.
    func clear(_ session: TranscriptSession) {
        guard recordingID != session.id else { return }
        for seg in session.segments { store.context.delete(seg) }
        session.segments = []
        session.summary = ""
        session.summaryVia = ""
        session.totalSeconds = 0
        session.summaryFromOffset = 0
        session.summaryFromAt = 0
        viewFrom.removeValue(forKey: session.id)
        session.updatedAt = Date()
        summaryState[session.id] = .idle
        errorText = nil
        store.save()
    }

    /// Changes the translate-to language and re-translates what is already in the session.
    func setTargetLanguage(_ code: String, for session: TranscriptSession) {
        guard code != session.target.code else { return }
        session.targetLanguage = code
        store.save()
        refreshAppleStatus(for: session)
        if recordingID == session.id {
            liveTask?.cancel()
            liveTranslation = ""
            liveSource = ""
        }
        translateMissing(in: session)
    }

    /// Shows an error unless it is just a cancelled task (we cancel stale translations on purpose); keeps the first one.
    private func report(_ error: Error) {
        if Self.isCancellation(error) { return }
        if errorText == nil { errorText = error.localizedDescription }
    }

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return true }
        if let e = error as? LLMError, case .network(let m) = e, m.lowercased().contains("cancel") { return true }
        return ns.localizedDescription.contains("CancellationError")
    }

    func setSourceLanguage(_ code: String, for session: TranscriptSession) {
        session.sourceLanguage = code
        UserDefaults.standard.set(code, forKey: Self.sourceLanguageKey)
        store.save()
        refreshAppleStatus(for: session)
    }

    // MARK: Recording

    func start(_ session: TranscriptSession) {
        guard phase == .idle else { return }
        errorText = nil
        guard LiveTranslator.appleOnly || APIKeyStore.readKey() != nil else {
            errorText = LLMError.noKey.localizedDescription
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            errorText = tr("Cần quyền Screen Recording (Cài đặt hệ thống → Quyền riêng tư) để ghi âm thanh hệ thống.",
                           "Screen Recording permission is needed (System Settings → Privacy) to capture system audio.")
            return
        }
        let engine: TranscriptionEngine
        switch LiveTranslator.appleOnly ? TranscriptionEngineID.apple : TranscriptionEngineID.current {
        case .openai, .openaiBatch:
            let code = session.sourceLanguage == "auto" ? nil : OpenAITranscriber.isoCode(for: session.sourceLanguage)
            engine = TranscriptionEngineID.current == .openai ? OpenAIRealtimeEngine(language: code) : OpenAITranscriptionEngine(language: code)
        case .apple:
            guard #available(macOS 26, *) else {
                errorText = tr("Engine Apple cần macOS 26. Chọn OpenAI trong Cài đặt.", "The Apple engine needs macOS 26. Pick OpenAI in Settings.")
                return
            }
            guard session.sourceLanguage != "auto" else {
                errorText = tr("Engine Apple cần chọn ngôn ngữ nguồn (không dùng Tự nhận diện).", "The Apple engine needs a fixed source language (not Auto).")
                return
            }
            engine = AppleSpeechEngine(locale: Locale(identifier: session.sourceLanguage))
        }

        phase = .starting
        recordingID = session.id
        refreshAppleStatus(for: session)
        baseOffset = session.resumeOffset
        sampleCount = 0
        elapsed = baseOffset
        let sid = session.id
        Task {
            do {
                if LiveTranslator.appleOnly, session.sourceLanguage != session.target.code {
                    guard #available(macOS 26, *), await AppleTranslator.status(from: session.sourceLanguage, to: session.target.code) == .ready else {
                        throw LLMError.provider(tr("Chế độ Apple only cần gói ngôn ngữ \(session.sourceLanguage) → \(session.target.code). Mở nút bánh răng ⚙︎ trong phiên và bấm Tải gói ngôn ngữ.",
                                                   "Apple only needs the \(session.sourceLanguage) → \(session.target.code) language pack. Open the gear button ⚙︎ in the session and press Download language pack."))
                    }
                }
                try await engine.start(
                    onPartial: { id, text in Task { @MainActor in self.partial(id: id, text: text, sessionID: sid) } },
                    onSegment: { seg in Task { @MainActor in self.received(seg, sessionID: sid) } },
                    onError: { err in Task { @MainActor in self.report(err) } })
                let cap = SystemAudioCapture()
                try await cap.start(
                    onSamples: { [weak self] samples in
                        engine.feed(samples)
                        Task { @MainActor in self?.sampleCount += samples.count }
                    },
                    onStop: { err in
                        Task { @MainActor in
                            if self.phase == .recording { if let err { self.report(err) }; self.stop() }
                        }
                    })
                self.engine = engine
                self.capture = cap
                self.phase = .recording
                self.startTimer()
            } catch {
                await engine.finish()
                self.report(error)
                self.reset()
            }
        }
    }

    func stop() {
        guard phase == .recording || phase == .starting else { return }
        phase = .stopping
        tick?.invalidate()
        tick = nil
        let cap = capture, eng = engine, sid = recordingID
        let seconds = Double(sampleCount) / AudioChunker.sampleRate
        Task {
            await cap?.stop()
            await eng?.finish()
            if let s = self.session(withID: sid) {
                s.totalSeconds = self.baseOffset + seconds
                s.updatedAt = Date()
                self.store.save()
            }
            self.reset()
        }
    }

    private func reset() {
        SpeechOutput.shared.stop()
        capture = nil
        engine = nil
        recordingID = nil
        livePartials = [:]
        pendingPartials = [:]
        liveTranslation = ""
        liveSource = ""
        livePending = nil
        spokenWords = 0
        lastPartialText = ""
        lastPartialStable = 0
        phraseQueue = []
        recentPhrases = []
        liveTask?.cancel()
        liveTask = nil
        phase = .idle
        tick?.invalidate()
        tick = nil
    }

    /// Saves the recorded time of the session being recorded (also done on Stop).
    private func persistElapsed() {
        guard let s = session(withID: recordingID) else { return }
        s.totalSeconds = max(s.totalSeconds, elapsed)
        store.save()
    }

    private func startTimer() {
        tickCount = 0
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .recording else { return }
                self.elapsed = self.baseOffset + Double(self.sampleCount) / AudioChunker.sampleRate
                self.tickCount += 1
                if self.tickCount % 10 == 0 { self.persistElapsed() }      // every ~5 s, so a crash or relaunch loses no time
            }
        }
    }

    // MARK: Segments + translation

    /// Engines can emit dozens of partials per second: publish at most ~8 updates/s and translate only the newest text.
    private func partial(id: String, text: String, sessionID: UUID) {
        guard recordingID == sessionID else { return }
        if text.isEmpty {
            pendingPartials.removeValue(forKey: id)
            livePartials.removeValue(forKey: id)
            return
        }
        pendingPartials[id] = text
        guard !partialFlushScheduled else { return }
        partialFlushScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            self.partialFlushScheduled = false
            guard self.recordingID == sessionID else { return }
            if self.livePartials != self.pendingPartials { self.livePartials = self.pendingPartials }
            if let latest = self.pendingPartials.values.max(by: { $0.count < $1.count }), latest.count >= 6 {
                self.translateLive(latest, sessionID: sessionID)
                if self.earlyVoice { self.speakEarly(latest, sessionID: sessionID) }
            }
        }
    }

    private static func normalized(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Streams a translation of the sentence still being spoken; if more words arrive meanwhile, restarts once with the newest text.
    private func translateLive(_ text: String, sessionID: UUID) {
        guard text != liveSource else { return }
        guard liveTask == nil else { livePending = text; return }
        liveSource = text
        let target = session(withID: sessionID)?.target ?? OutputLanguage.explain
        let previous = recentOriginals(sessionID: sessionID, before: .infinity)
        let appleNow = (session(withID: sessionID)).map { appleIsUsable($0) } ?? false
        if LiveTranslator.appleOnly, !appleNow { liveSource = ""; return }      // Apple only: never fall back to OpenAI
        liveTask = Task {
            do {
                if appleNow, let sess = self.session(withID: sessionID) {
                    // on-device: no streaming needed, the whole phrase is ready in tens of milliseconds
                    let r = try await self.quickTranslate(text, previous: [], session: sess, phrase: false)
                    if self.liveSource == text { self.liveTranslation = r.text; self.liveIsApple = r.apple }
                } else {
                    self.liveIsApple = false
                    var acc = ""
                    for try await d in self.translationClient().streamText(
                        instructions: MeetingPrompts.translateSystem(target: target),
                        input: MeetingPrompts.translatePrompt(text: text, previous: previous)) {
                        acc += d
                        if self.liveSource == text { self.liveTranslation = acc.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                }
            } catch {
                self.report(error)
            }
            self.liveTask = nil
            if let next = self.livePending {
                self.livePending = nil
                if next != self.liveSource, self.recordingID == sessionID { self.translateLive(next, sessionID: sessionID) }
            }
        }
    }

    private func translationClient() -> OpenAIClient {
        let m = UserDefaults.standard.string(forKey: Self.translateModelKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        // gpt-4.1-nano was retired by OpenAI (and gpt-5.4-nano is marked deprecated): map stored choices of them to the current small model
        let model = m.isEmpty || m == "gpt-4.1-nano" || m == "gpt-5.4-nano" ? Self.defaultTranslateModel : m
        return OpenAIClient(model: model)
    }

    /// Pressing Summary generates a summary right away (default on); switchable in the summary popup.
    static let autoSummaryKey = "meetingAutoSummary"
    static let translateModelKey = "meetingTranslateModel"
    static let defaultTranslateModel = "gpt-5.6-luna"

    private func recentOriginals(sessionID: UUID, before: Double) -> [String] {
        guard let s = session(withID: sessionID) else { return [] }
        return Array(s.sortedSegments.filter { $0.startOffset < before }.suffix(2).map(\.original))
    }

    private func received(_ seg: TranscribedSegment, sessionID: UUID) {
        guard let session = session(withID: sessionID) else { return }
        let m = TranscriptSegment(start: baseOffset + seg.start, end: baseOffset + max(seg.end, seg.start), original: seg.text)
        store.context.insert(m)
        m.session = session
        session.updatedAt = Date()
        store.save()
        // Reuse the live translation only if its stream finished for exactly this sentence; otherwise translate afresh.
        if liveTask == nil, !liveIsApple || LiveTranslator.appleOnly, !liveTranslation.isEmpty, Self.normalized(liveSource) == Self.normalized(seg.text) {
            m.translation = liveTranslation
            m.translationLanguage = session.target.code
            store.save()
            speak(m)
        } else {
            translate(m)
        }
        if earlyVoice { speakRemainder(of: seg.text, sessionID: sessionID) }
        liveTask?.cancel()
        liveTranslation = ""
        liveSource = ""
        livePending = nil
    }

    // MARK: Apple on-device translation (live line + early speech)

    /// Re-checks whether the Apple language pack for this session's pair is installed.
    func refreshAppleStatus(for session: TranscriptSession) {
        guard recordingID == nil || recordingID == session.id else { return }
        let src = session.sourceLanguage, dst = session.target.code
        Task {
            guard #available(macOS 26, *) else { self.appleStatus = .notApplicable; return }
            self.appleStatus = await AppleTranslator.status(from: src, to: dst)
        }
    }

    private func appleIsUsable(_ session: TranscriptSession) -> Bool {
        guard #available(macOS 26, *) else { return false }
        return (LiveTranslator.current == .apple || LiveTranslator.appleOnly) && appleStatus == .ready
            && session.sourceLanguage != "auto" && session.sourceLanguage != session.target.code
    }

    /// Fast translation for speech and the live line: Apple on-device when ready, otherwise OpenAI (streamed to completion).
    private func quickTranslate(_ text: String, previous: [String], session: TranscriptSession, phrase: Bool) async throws -> (text: String, apple: Bool) {
        if #available(macOS 26, *), appleIsUsable(session) {
            do {
                let out = try await AppleTranslator.shared.translate(text, from: session.sourceLanguage, to: session.target.code)
                return (out, true)
            } catch {
                if LiveTranslator.appleOnly { throw error }
                appleStatus = .needsDownload          // not installed after all, or failed: fall back to OpenAI from now on
            }
        }
        if LiveTranslator.appleOnly {
            throw LLMError.provider(tr("Apple only: chưa dịch được (thiếu gói ngôn ngữ hoặc ngôn ngữ nói là Tự nhận diện).",
                                       "Apple only: cannot translate (language pack missing, or spoken language is Auto)."))
        }
        var out = ""
        for try await d in translationClient().streamText(
            instructions: phrase ? MeetingPrompts.phraseSystem(target: session.target) : MeetingPrompts.translateSystem(target: session.target),
            input: phrase ? MeetingPrompts.phrasePrompt(text: text, previous: previous) : MeetingPrompts.translatePrompt(text: text, previous: previous)) {
            out += d
        }
        return (out.trimmingCharacters(in: .whitespacesAndNewlines), false)
    }

    // MARK: Early speech (phrase by phrase)

    private var earlyVoice: Bool { SpeechOutput.enabled && SpeechOutput.early && phase == .recording }

    /// Takes the stable beginning of the sentence being spoken (up to the last punctuation, or all but the last 2 words once
    /// 8 are waiting), translates it on its own and reads it, without waiting for the sentence to end.
    private func speakEarly(_ text: String, sessionID: UUID) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count < spokenWords { spokenWords = 0 }        // text was revised or a new sentence started
        if text != lastPartialText {
            let previous = lastPartialText.split(whereSeparator: \.isWhitespace).map(String.init)
            lastPartialStable = PhraseCutter.stableCount(previous: previous, current: words)
            lastPartialText = text
        }
        // On-device translation is fast, so phrases can be shorter; OpenAI needs a bit more text per request.
        let fast = session(withID: sessionID).map { appleIsUsable($0) } ?? false
        guard let c = PhraseCutter.cut(words: words, alreadySpoken: spokenWords, stableCount: lastPartialStable,
                                       fallbackWords: fast ? 4 : 6) else { return }
        let chunk = words[spokenWords..<c].joined(separator: " ")
        spokenWords = c
        enqueuePhrase(chunk, sessionID: sessionID)
    }

    /// The sentence is final: read whatever part was not read early.
    private func speakRemainder(of text: String, sessionID: UUID) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let rest = words.dropFirst(min(spokenWords, words.count)).joined(separator: " ")
        spokenWords = 0
        lastPartialText = ""
        lastPartialStable = 0
        if !rest.isEmpty { enqueuePhrase(rest, sessionID: sessionID) }
    }

    private func enqueuePhrase(_ text: String, sessionID: UUID) {
        phraseSeq += 1
        phraseQueue.append((phraseSeq, text))
        if phraseQueue.count > 3 { phraseQueue.removeFirst(phraseQueue.count - 2) }     // fell behind: skip the oldest
        guard !phraseRunning else { return }
        phraseRunning = true
        Task { await self.drainPhrases(sessionID) }
    }

    /// Translates queued phrases strictly one after another so they are read in order.
    private func drainPhrases(_ sid: UUID) async {
        defer { phraseRunning = false }
        while !phraseQueue.isEmpty, recordingID == sid, let session = session(withID: sid) {
            let item = phraseQueue.removeFirst()
            let target = session.target
            do {
                let r = try await quickTranslate(item.text, previous: Array(recentPhrases.suffix(2)), session: session, phrase: true)
                recentPhrases.append(item.text)
                SpeechOutput.shared.enqueue(r.text, order: item.seq, languageCode: target.code)
            } catch {
                report(error)
            }
        }
    }

    /// Reads a freshly translated line aloud while its session is being recorded and speech output is on.
    private func speak(_ segment: TranscriptSegment) {
        guard phase == .recording, segment.session?.id == recordingID, SpeechOutput.enabled, !SpeechOutput.early,
              !segment.translation.isEmpty, let code = segment.session?.target.code else { return }
        SpeechOutput.shared.enqueue(segment.translation, order: segment.startOffset, languageCode: code)
    }

    /// Queues a translation (at most `maxParallelTranslations` run at once, so a burst of fast speech cannot flood the API).
    func translate(_ segment: TranscriptSegment) {
        let id = segment.id
        guard !translating.contains(id), segment.session != nil else { return }
        translating.insert(id)
        rowState(id).translating = true
        segment.translateFailed = false
        queue.append(segment)
        pump()
    }

    private func pump() {
        while running < Self.maxParallelTranslations, !queue.isEmpty {
            let seg = queue.removeFirst()
            running += 1
            Task {
                await self.runTranslation(seg)
                self.running -= 1
                self.pump()
            }
        }
    }

    private func runTranslation(_ segment: TranscriptSegment) async {
        let id = segment.id
        defer {
            translating.remove(id)
            let st = rowState(id)
            st.translating = false
            st.streaming = ""
        }
        guard segment.modelContext != nil, let session = segment.session else { return }
        let target = session.target
        let start = segment.startOffset
        let previous = Array(session.sortedSegments.filter { $0.startOffset < start }.suffix(2).map(\.original))
        let text = segment.original
        if LiveTranslator.appleOnly {
            do {
                let out: String
                if session.sourceLanguage == target.code { out = text }           // nothing to translate
                else {
                    guard #available(macOS 26, *), appleStatus == .ready || session.sourceLanguage != "auto" else {
                        throw LLMError.provider(tr("Apple only cần macOS 26 và ngôn ngữ nói cụ thể.", "Apple only needs macOS 26 and a fixed spoken language."))
                    }
                    out = try await AppleTranslator.shared.translate(text, from: session.sourceLanguage, to: target.code)
                }
                guard segment.modelContext != nil else { return }
                segment.translation = out
                segment.translationLanguage = target.code
                speak(segment)
            } catch {
                guard segment.modelContext != nil else { return }
                segment.translateFailed = true
                report(error)
            }
            store.save()
            return
        }
        do {
            var acc = ""
            for try await d in translationClient().streamText(
                instructions: MeetingPrompts.translateSystem(target: target),
                input: MeetingPrompts.translatePrompt(text: text, previous: previous)) {
                acc += d
                rowState(id).streaming = acc.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard segment.modelContext != nil else { return }
            let out = acc.trimmingCharacters(in: .whitespacesAndNewlines)
            if out.isEmpty { throw LLMError.badOutput }
            segment.translation = out                  // one database write per segment, not one per token
            segment.translationLanguage = target.code
            speak(segment)
        } catch {
            guard segment.modelContext != nil else { return }
            segment.translateFailed = true
            report(error)
        }
        store.save()
    }

    /// Translates every segment that has no translation in the current explain language (failed ones, or after a language change).
    func translateMissing(in session: TranscriptSession, retranslateAll: Bool = false) {
        let target = session.target.code
        for s in session.sortedSegments where retranslateAll || s.translation.isEmpty || s.translationLanguage != target {
            translate(s)
        }
    }

    // MARK: Summary

    func summarize(_ session: TranscriptSession) {
        let sid = session.id
        guard summaryState[sid] != .loading else { return }
        let cut = viewFrom[sid]
        let visible = visibleSegments(session)
        guard !visible.isEmpty else {
            summaryState[sid] = .failed(cut != nil ? tr("Chưa có nội dung nào sau lúc xoá màn hình. Bấm \"Toàn bộ\" để tóm tắt cả phiên.",
                                                         "Nothing since the screen was cleared. Press \"Full\" to summarize the whole session.")
                                                    : tr("Chưa có nội dung để tóm tắt.", "Nothing to summarize yet."))
            return
        }
        let fromOffset = cut == nil ? 0 : (visible.first?.startOffset ?? 0)
        let sel = SummaryModel.effective          // its own model if chosen in the summary popup, else the chat one
        let target = session.target
        let transcript = MeetingPrompts.transcriptForSummary(session, since: cut)
        let askBack = MeetingPrompts.askBackLanguage(for: session)
        summaryState[sid] = .loading
        Task {
            do {
                let text = try await LLMRouter.chat(sel, system: MeetingPrompts.summarySystem(target: target, askBack: askBack),
                                                    prompt: "Transcript:\n\(transcript)\n\nWrite the summary now.")
                guard session.modelContext != nil else { return }
                session.summary = text
                session.summaryFromOffset = fromOffset
                session.summaryFromAt = cut?.timeIntervalSince1970 ?? 0
                session.summaryVia = sel.label
                session.updatedAt = Date()
                self.store.save()
                self.summaryState[sid] = .idle
            } catch {
                self.summaryState[sid] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Export

    func export(_ session: TranscriptSession, mode: MeetingExportMode) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = MeetingExporter.fileName(for: session, mode: mode)
        panel.allowedContentTypes = [.plainText]
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            let md = MeetingExporter.markdown(for: session, mode: mode)
            try? md.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func copy(_ session: TranscriptSession, mode: MeetingExportMode) {
        ClipboardService.copy(MeetingExporter.markdown(for: session, mode: mode))
    }
}


/// What is being said right now: the sentence in progress, its live translation, and the recording clock.
@MainActor
final class LiveState: ObservableObject {
    @Published var partials: [String: String] = [:]
    @Published var translation = ""
    @Published var elapsed: Double = 0
}

/// Per-line progress of an in-flight translation; each transcript row observes only its own.
@MainActor
@Observable
final class RowState {
    var streaming = ""
    var translating = false
}
