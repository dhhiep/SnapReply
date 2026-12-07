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
    @Published private(set) var elapsed: Double = 0          // seconds of the current session while recording
    @Published var errorText: String?
    @Published private(set) var liveTranslation = ""                  // streamed translation of the sentence being spoken
    @Published private(set) var livePartials: [String: String] = [:]    // sentence being spoken now (engine item id -> text)
    @Published private(set) var summaryState: [UUID: SummaryState] = [:]
    @Published private(set) var translating: Set<UUID> = []    // segment ids queued or being translated
    @Published private(set) var streaming: [UUID: String] = [:]  // text of in-flight translations (kept out of the database until complete)

    private let store = ThreadStore.shared
    private var capture: SystemAudioCapture?
    private var engine: TranscriptionEngine?
    private var baseOffset: Double = 0                         // session.totalSeconds when this recording began
    private var sampleCount = 0
    private var tick: Timer?
    private var liveSource = ""                  // text liveTranslation belongs to
    private var liveTask: Task<Void, Never>?
    private var livePending: String?
    private var pendingPartials: [String: String] = [:]
    private var partialFlushScheduled = false
    private var queue: [TranscriptSegment] = []
    private var running = 0
    private static let maxParallelTranslations = 3

    var isRecording: Bool { phase == .recording }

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

    /// Removes the transcript, translation, summary and recorded time; the session itself stays.
    func clear(_ session: TranscriptSession) {
        guard recordingID != session.id else { return }
        for seg in session.segments { store.context.delete(seg) }
        session.segments = []
        session.summary = ""
        session.summaryVia = ""
        session.totalSeconds = 0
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
        if recordingID == session.id {
            liveTask?.cancel()
            liveTranslation = ""
            liveSource = ""
        }
        translateMissing(in: session)
    }

    func setSourceLanguage(_ code: String, for session: TranscriptSession) {
        session.sourceLanguage = code
        UserDefaults.standard.set(code, forKey: Self.sourceLanguageKey)
        store.save()
    }

    // MARK: Recording

    func start(_ session: TranscriptSession) {
        guard phase == .idle else { return }
        errorText = nil
        guard APIKeyStore.readKey() != nil else {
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
        switch TranscriptionEngineID.current {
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
        baseOffset = session.totalSeconds
        sampleCount = 0
        elapsed = baseOffset
        let sid = session.id
        Task {
            do {
                try await engine.start(
                    onPartial: { id, text in Task { @MainActor in self.partial(id: id, text: text, sessionID: sid) } },
                    onSegment: { seg in Task { @MainActor in self.received(seg, sessionID: sid) } },
                    onError: { err in Task { @MainActor in self.errorText = err.localizedDescription } })
                let cap = SystemAudioCapture()
                try await cap.start(
                    onSamples: { [weak self] samples in
                        engine.feed(samples)
                        Task { @MainActor in self?.sampleCount += samples.count }
                    },
                    onStop: { err in
                        Task { @MainActor in
                            if self.phase == .recording { self.errorText = err?.localizedDescription; self.stop() }
                        }
                    })
                self.engine = engine
                self.capture = cap
                self.phase = .recording
                self.startTimer()
            } catch {
                await engine.finish()
                self.errorText = error.localizedDescription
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
        capture = nil
        engine = nil
        recordingID = nil
        livePartials = [:]
        pendingPartials = [:]
        liveTranslation = ""
        liveSource = ""
        livePending = nil
        liveTask?.cancel()
        liveTask = nil
        phase = .idle
        tick?.invalidate()
        tick = nil
    }

    private func startTimer() {
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .recording else { return }
                self.elapsed = self.baseOffset + Double(self.sampleCount) / AudioChunker.sampleRate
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
        liveTask = Task {
            do {
                var acc = ""
                for try await d in self.translationClient().streamText(
                    instructions: MeetingPrompts.translateSystem(target: target),
                    input: MeetingPrompts.translatePrompt(text: text, previous: previous)) {
                    acc += d
                    if self.liveSource == text { self.liveTranslation = acc.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
            } catch {
                if self.errorText == nil { self.errorText = error.localizedDescription }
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
        return OpenAIClient(model: m.isEmpty ? Self.defaultTranslateModel : m)
    }

    static let translateModelKey = "meetingTranslateModel"
    static let defaultTranslateModel = "gpt-4.1-mini"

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
        if liveTask == nil, !liveTranslation.isEmpty, Self.normalized(liveSource) == Self.normalized(seg.text) {
            m.translation = liveTranslation
            m.translationLanguage = session.target.code
            store.save()
        } else {
            translate(m)
        }
        liveTask?.cancel()
        liveTranslation = ""
        liveSource = ""
        livePending = nil
    }

    /// Queues a translation (at most `maxParallelTranslations` run at once, so a burst of fast speech cannot flood the API).
    func translate(_ segment: TranscriptSegment) {
        let id = segment.id
        guard !translating.contains(id), segment.session != nil else { return }
        translating.insert(id)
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
        defer { translating.remove(id); streaming.removeValue(forKey: id) }
        guard segment.modelContext != nil, let session = segment.session else { return }
        let target = session.target
        let start = segment.startOffset
        let previous = Array(session.sortedSegments.filter { $0.startOffset < start }.suffix(2).map(\.original))
        let text = segment.original
        do {
            var acc = ""
            for try await d in translationClient().streamText(
                instructions: MeetingPrompts.translateSystem(target: target),
                input: MeetingPrompts.translatePrompt(text: text, previous: previous)) {
                acc += d
                streaming[id] = acc.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard segment.modelContext != nil else { return }
            let out = acc.trimmingCharacters(in: .whitespacesAndNewlines)
            if out.isEmpty { throw LLMError.badOutput }
            segment.translation = out                  // one database write per segment, not one per token
            segment.translationLanguage = target.code
        } catch {
            guard segment.modelContext != nil else { return }
            segment.translateFailed = true
            if errorText == nil { errorText = error.localizedDescription }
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
        guard !session.segments.isEmpty else {
            summaryState[sid] = .failed(tr("Chưa có nội dung để tóm tắt.", "Nothing to summarize yet."))
            return
        }
        let sel = ProviderSelection.current
        let target = session.target
        let transcript = MeetingPrompts.transcriptForSummary(session)
        summaryState[sid] = .loading
        Task {
            do {
                let text = try await LLMRouter.chat(sel, system: MeetingPrompts.summarySystem(target: target),
                                                    prompt: "Transcript:\n\(transcript)\n\nWrite the summary now.")
                guard session.modelContext != nil else { return }
                session.summary = text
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
