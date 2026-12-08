import Foundation
import Synchronization
@testable import LocalKit

/// Synthetic "speech" whose content a fake recognizer can read back: every vocabulary word is a
/// 250 ms sine burst with a word-specific amplitude, separated by 60 ms near-silent gaps. The
/// same word always produces identical audio, so natural repetitions ("thank you thank you")
/// are acoustically real repetitions, and a window that starts inside the 1 s overlap really
/// re-transcribes the words already committed — exactly the situation de-duplication handles.
enum WordAudio {
    static let rate = 16_000
    static let wordSamples = 4_000
    static let gapSamples = 960
    static let base: Float = 0.05
    static let step: Float = 0.004

    static func vocabulary(for scripts: [[String]]) -> [String] {
        var v: [String] = []
        for s in scripts { for w in s where !v.contains(w) { v.append(w) } }
        return v
    }

    static func noise(_ n: Int, seed: inout UInt64, amplitude: Float = 0.001) -> [Float] {
        (0..<n).map { _ in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Float(seed >> 40) / Float(1 << 24) * 2 - 1) * amplitude
        }
    }

    static func render(_ words: [String], vocabulary: [String], seed: inout UInt64) -> [Float] {
        var out: [Float] = []
        for w in words {
            let k = vocabulary.firstIndex(of: w)!
            let a = base + step * Float(k)
            out += (0..<wordSamples).map { i in a * sin(2 * .pi * 250 * Float(i) / Float(rate)) }
            out += noise(gapSamples, seed: &seed)
        }
        return out
    }

    /// Reads words back: runs of loud 20 ms frames; the run's median frame RMS × √2 is the sine
    /// amplitude (250 Hz = exactly 5 periods per 320-sample frame) → vocabulary index. Robust to
    /// added background noise, unlike the peak.
    static func decode(_ samples: [Float], vocabulary: [String]) -> [String] {
        let n = 320
        var words: [String] = []
        var run: [Float] = []
        func flush() {
            defer { run.removeAll() }
            // Fragments under 60 ms (a word clipped at a window edge) are not recognized, and the
            // run's edge frames (partly gap) are excluded from the amplitude estimate.
            guard run.count >= 3 else { return }
            let inner = run.dropFirst().dropLast().sorted()
            let median = inner[inner.count / 2]
            let k = Int(((median * Float(2).squareRoot() - base) / step).rounded())
            if k >= 0, k < vocabulary.count { words.append(vocabulary[k]) }
        }
        var i = 0
        while i + n <= samples.count {
            let frame = samples[i..<(i + n)]
            let rms = (frame.reduce(0) { $0 + $1 * $1 } / Float(n)).squareRoot()
            if rms > 0.01 { run.append(rms) } else { flush() }
            i += n
        }
        flush()
        return words
    }
}

/// Deterministic SpeechTranscriber for tests.
final class FakeTranscriber: SpeechTranscriber, @unchecked Sendable {
    struct Call: Sendable { let seconds: Double; let language: String?; let partial: Bool }
    let vocabulary: [String]
    let delay: Double
    let language: String
    let output: (@Sendable ([String]) -> String)?
    let calls = Mutex<[Call]>([])

    init(vocabulary: [String], delay: Double = 0.01, language: String = "en", output: (@Sendable ([String]) -> String)? = nil) {
        self.vocabulary = vocabulary
        self.delay = delay
        self.language = language
        self.output = output
    }

    func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult? {
        calls.withLock { $0.append(Call(seconds: Double(samples.count) / 16000, language: language, partial: partial)) }
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
        if abort?.isSet == true { return nil }
        let words = WordAudio.decode(samples, vocabulary: vocabulary)
        let text = output?(words) ?? words.joined(separator: " ")
        return TranscriptResult(text: text, language: language ?? self.language,
                                whisper: WhisperScores(noSpeechProb: 0.01, meanTokenProb: 0.9),
                                decodeSeconds: delay, detectSeconds: 0)
    }
}

/// Collects LocalUpdates with arrival order.
final class UpdateLog: Sendable {
    let updates = Mutex<[LocalUpdate]>([])
    func record(_ u: LocalUpdate) { updates.withLock { $0.append(u) } }
    func waitForFinals(_ n: Int, timeout: Double = 5) async {
        let deadline = Date().addingTimeInterval(timeout)
        while finals.count < n, Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }
    var all: [LocalUpdate] { updates.withLock { $0 } }
    var finals: [LocalUpdate] { all.filter(\.isFinal) }
}

extension LocalRecognizer {
    /// Pushes audio in 100 ms chunks (as fast as possible), letting the worker interleave.
    /// `pace` = wall seconds per chunk (0 = as fast as possible).
    func feed(_ audio: [Float], chunk: Int = 1600, yieldEvery: Int = 1, pace: Double = 0) async {
        var i = 0, n = 0
        while i < audio.count {
            await push(Array(audio[i..<min(audio.count, i + chunk)]))
            i += chunk
            n += 1
            if pace > 0 {
                try? await Task.sleep(nanoseconds: UInt64(pace * 1e9))
            } else if n % yieldEvery == 0 {
                await Task.yield()
            }
        }
    }
}

func testConfig(maxUtterance: Double = 6, overlap: Double = 1.0, search: Double = 2.0) -> LocalRecognizer.Config {
    var c = LocalRecognizer.Config()
    c.segmenter.maxUtteranceSeconds = maxUtterance
    c.segmenter.overlapSeconds = overlap
    c.segmenter.splitSearchSeconds = search
    return c
}
