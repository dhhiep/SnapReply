import AVFoundation
import Foundation
import Speech

/// On-device recognition with Apple's SpeechAnalyzer (macOS 26+). Needs a fixed source language;
/// the language model is downloaded once by the system.
@available(macOS 26, *)
final class AppleSpeechEngine: TranscriptionEngine, @unchecked Sendable {
    private let locale: Locale
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?
    private let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioChunker.sampleRate, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private let convertLock = NSLock()

    init(locale: Locale) { self.locale = locale }

    func start(onPartial: @escaping @Sendable (String, String) -> Void,
               onSegment: @escaping @Sendable (TranscribedSegment) -> Void,
               onError: @escaping @Sendable (Error) -> Void) async throws {
        guard SpeechTranscriber.isAvailable else {
            throw LLMError.provider(tr("Máy này không hỗ trợ nhận dạng giọng nói trên thiết bị.", "On-device speech recognition is not available on this Mac."))
        }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw LLMError.provider(tr("Apple chưa hỗ trợ ngôn ngữ này trên thiết bị. Chọn engine OpenAI.", "Apple does not support this language on-device. Use the OpenAI engine."))
        }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await req.downloadAndInstall()        // first use of a language only
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw LLMError.provider(tr("Không chọn được định dạng âm thanh.", "No compatible audio format."))
        }
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        install(format: format, input: cont)
        self.analyzer = analyzer

        results = Task {
            do {
                for try await r in transcriber.results {
                    let text = String(r.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    guard r.isFinal else { onPartial("apple", text); continue }
                    onPartial("apple", "")
                    let start = r.range.start.seconds, end = r.range.end.seconds
                    onSegment(TranscribedSegment(start: start.isFinite ? start : 0, end: end.isFinite ? end : 0, text: text))
                }
            } catch {
                if !MeetingsController.isCancellation(error) { onError(error) }
            }
        }
        try await analyzer.start(inputSequence: stream)
    }

    private func install(format: AVAudioFormat, input cont: AsyncStream<AnalyzerInput>.Continuation) {
        lock.lock(); defer { lock.unlock() }
        targetFormat = format
        converter = AVAudioConverter(from: sourceFormat, to: format)
        input = cont
    }

    /// Detaches the input so feed() stops sending before the stream is closed.
    private func takeInput() -> AsyncStream<AnalyzerInput>.Continuation? {
        lock.lock(); defer { lock.unlock() }
        let c = input
        input = nil
        return c
    }

    func feed(_ samples: [Float]) {
        lock.lock()
        let converter = self.converter, targetFormat = self.targetFormat, input = self.input
        lock.unlock()
        guard let converter, let targetFormat, let input, !samples.isEmpty,
              let src = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        src.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
        guard let dst = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64) else { return }
        var consumed = false
        var err: NSError?
        convertLock.lock(); defer { convertLock.unlock() }
        converter.convert(to: dst, error: &err) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return src
        }
        if err == nil, dst.frameLength > 0 { input.yield(AnalyzerInput(buffer: dst)) }
    }

    func finish() async {
        takeInput()?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
        analyzer = nil
        results = nil
    }
}
