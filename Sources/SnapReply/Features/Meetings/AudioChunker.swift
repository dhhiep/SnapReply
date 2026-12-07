import Foundation

/// A stretch of speech cut out of the live audio stream.
struct AudioChunk {
    var samples: [Float]          // mono, `AudioChunker.sampleRate`
    var startSeconds: Double      // offset of the first sample from the start of the recording
    var duration: Double { Double(samples.count) / AudioChunker.sampleRate }
}

/// Cuts a continuous mono 16 kHz stream into speech chunks at pauses (energy based, no model).
/// Silence before speech is dropped; a chunk ends after `silenceSeconds` of quiet once it is at least
/// `minSeconds` long, or is force-cut at `maxSeconds`.
struct AudioChunker {
    static let sampleRate: Double = 16_000

    var minSeconds = 1.5
    var maxSeconds = 8.0
    var silenceSeconds = 0.4
    var silenceRMS: Float = 0.006

    private let frameSize = 1_600                       // 100 ms
    private var pending: [Float] = []                   // not yet a full frame
    private var current: [Float] = []
    private var currentStart: Double = 0
    private var hasSpeech = false
    private var trailingSilentFrames = 0
    private var framesSeen = 0

    init() {}

    /// Feeds samples; returns the chunks completed by them.
    mutating func feed(_ samples: [Float]) -> [AudioChunk] {
        pending.append(contentsOf: samples)
        var out: [AudioChunk] = []
        while pending.count >= frameSize {
            let frame = Array(pending.prefix(frameSize))
            pending.removeFirst(frameSize)
            let frameStart = Double(framesSeen * frameSize) / Self.sampleRate
            framesSeen += 1
            if let c = process(frame, start: frameStart) { out.append(c) }
        }
        return out
    }

    /// Emits whatever speech is left (call when recording stops).
    mutating func flush() -> AudioChunk? {
        current.append(contentsOf: pending)
        pending.removeAll()
        defer { reset() }
        guard hasSpeech, Double(current.count) / Self.sampleRate >= 0.5 else { return nil }
        return AudioChunk(samples: current, startSeconds: currentStart)
    }

    private mutating func process(_ frame: [Float], start: Double) -> AudioChunk? {
        let silent = Self.rms(frame) < silenceRMS
        if !hasSpeech {
            if silent { return nil }
            hasSpeech = true
            currentStart = start
        }
        current.append(contentsOf: frame)
        trailingSilentFrames = silent ? trailingSilentFrames + 1 : 0

        let seconds = Double(current.count) / Self.sampleRate
        let silentLongEnough = Double(trailingSilentFrames * frameSize) / Self.sampleRate >= silenceSeconds
        if (silentLongEnough && seconds >= minSeconds) || seconds >= maxSeconds {
            let chunk = AudioChunk(samples: current, startSeconds: currentStart)
            reset()
            return chunk
        }
        return nil
    }

    private mutating func reset() {
        current.removeAll(keepingCapacity: true)
        hasSpeech = false
        trailingSilentFrames = 0
    }

    static func rms(_ x: [Float]) -> Float {
        guard !x.isEmpty else { return 0 }
        var sum: Float = 0
        for v in x { sum += v * v }
        return (sum / Float(x.count)).squareRoot()
    }
}

/// 16-bit PCM mono WAV container for upload.
enum WAVEncoder {
    static func data(samples: [Float], sampleRate: Int = Int(AudioChunker.sampleRate)) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * Float(Int16.max))
            withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }
}
