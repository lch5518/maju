import Foundation
import Synchronization
import Testing
@testable import LocalKit

@Suite("Cohere language handling (no model)")
struct CohereLogicTests {
    @Test func scriptOfAutomaticTranscripts() {
        #expect(ScriptGuess.classify("네.") == .korean)
        #expect(ScriptGuess.classify("다니엘이 Gemini Whisper 빌드를 수정하고 있어요") == .korean)
        #expect(ScriptGuess.classify("Please don't ship 15 units yet.") == .english)
        #expect(ScriptGuess.classify("で") == .other)              // observed: isolated "네" in automatic mode
        #expect(ScriptGuess.classify("ね、まじゃよ。") == .other)
        #expect(ScriptGuess.classify("明天的会议时间开始。") == .other)
        #expect(ScriptGuess.classify("La réunion commence demain à 10 heures.") == .other)
        #expect(ScriptGuess.classify("Sí, claro.") == .other)
        #expect(ScriptGuess.classify("이에, 違います.") == .other)
        #expect(ScriptGuess.classify("15.") == ScriptGuess.none)
        #expect(ScriptGuess.classify("") == ScriptGuess.none)
    }

    typealias D = CohereRecheck.Decoded

    /// Values measured on the real Nano model (bench `recheck`, docs/COHERE.md).
    @Test func recheckKeepsTheLanguageTheModelScoresHigher() {
        // Isolated Korean "네" (automatic: "で"): KO wins.
        let ne = CohereRecheck.decide(english: D(language: "en", text: "the", tokens: 1, meanProbability: 0.405, minProbability: 0.405),
                                      korean: D(language: "ko", text: "네.", tokens: 2, meanProbability: 0.848, minProbability: 0.706))
        #expect(ne?.language == "ko" && ne?.text == "네.")
        // English "Yes." forced to Korean stays Latin "yes." (wrong script for KO): EN wins.
        let yes = CohereRecheck.decide(english: D(language: "en", text: "Yes.", tokens: 2, meanProbability: 0.968, minProbability: 0.956),
                                       korean: D(language: "ko", text: "yes.", tokens: 2, meanProbability: 0.765, minProbability: 0.568))
        #expect(yes?.language == "en" && yes?.text == "Yes.")
        // Korean "응" whose English decode is a confident-looking but lower "In,".
        let eung = CohereRecheck.decide(english: D(language: "en", text: "\"In,\"", tokens: 3, meanProbability: 0.525, minProbability: 0.337),
                                        korean: D(language: "ko", text: "응.", tokens: 2, meanProbability: 0.831, minProbability: 0.695))
        #expect(eung?.language == "ko")
    }

    @Test func recheckDropsSpeechInNeitherLanguage() {
        // Japanese sentence: both forced decodes stay Japanese.
        #expect(CohereRecheck.decide(
            english: D(language: "en", text: "明日の会議は10時に始まります。", tokens: 14, meanProbability: 0.974, minProbability: 0.671),
            korean: D(language: "ko", text: "明日の会議は10時に始まります。", tokens: 13, meanProbability: 0.949, minProbability: 0.454)) == nil)
        // Spanish "Sí, claro.": EN keeps the accent, KO is mostly Latin ("시, claro.") → not Korean.
        #expect(CohereRecheck.decide(
            english: D(language: "en", text: "Sí, claro.", tokens: 4, meanProbability: 0.805, minProbability: 0.227),
            korean: D(language: "ko", text: "시, claro.", tokens: 4, meanProbability: 0.754, minProbability: 0.309)) == nil)
        // Both unsure.
        #expect(CohereRecheck.decide(
            english: D(language: "en", text: "it", tokens: 1, meanProbability: 0.31, minProbability: 0.31),
            korean: D(language: "ko", text: "이", tokens: 1, meanProbability: 0.42, minProbability: 0.42)) == nil)
        // Nothing decoded.
        #expect(CohereRecheck.decide(
            english: D(language: "en", text: "", tokens: 0, meanProbability: 0, minProbability: 0),
            korean: D(language: "ko", text: "", tokens: 0, meanProbability: 0, minProbability: 0)) == nil)
    }

    @Test func probabilityOfArgmax() {
        let (i, p) = CohereRecheck.argmaxProbability([0, 0, log(2), 0])
        #expect(i == 2)
        #expect(abs(p - 0.4) < 1e-5)
    }

    @Test func detokenizeByteFallbackAndSpecials() {
        let vocab: [Int: String] = [5: "<|pnc|>", 10: "\u{2581}Hello", 11: "<0xEB>", 12: "<0x84>", 13: "<0xA4>", 14: "."]
        #expect(CohereRecheck.detokenize([10, 3, 5], vocabulary: vocab) == "Hello")
        #expect(CohereRecheck.detokenize([11, 12, 13, 14], vocabulary: vocab) == "네.")
    }

    @Test func textOnlyHallucinationRulesWithoutWhisperScores() {
        // No scores (Cohere): only empty/credit rules — a short weak phrase is kept, not judged by invented numbers.
        #expect(TextMerge.isHallucination("Thanks for watching!", scores: nil, voicedSeconds: 2))
        #expect(TextMerge.isHallucination("...", scores: nil, voicedSeconds: 1))
        #expect(!TextMerge.isHallucination("you", scores: nil, voicedSeconds: 0.3))
        #expect(!TextMerge.isHallucination("네.", scores: nil, voicedSeconds: 0.25))
        // With Whisper's own scores the Whisper rules still apply.
        #expect(TextMerge.isHallucination("you", scores: WhisperScores(noSpeechProb: 0.5, meanTokenProb: 0.7), voicedSeconds: 0.3))
    }

    @Test func abortFlagRunsHandlers() {
        let flag = AbortFlag()
        let hits = Mutex(0)
        flag.onSet { hits.withLock { $0 += 1 } }
        #expect(hits.withLock { $0 } == 0)
        flag.set()
        #expect(flag.isSet && hits.withLock { $0 } == 1)
        flag.onSet { hits.withLock { $0 += 1 } }   // already set: runs at once
        #expect(hits.withLock { $0 } == 2)
    }

    @Test func cancelledWaiterStopsWaitingWhileTheTaskContinues() async throws {
        let finished = Mutex(false)
        let slow = Task<Int, Error> {
            try? await Task.sleep(nanoseconds: 600_000_000)
            finished.withLock { $0 = true }
            return 7
        }
        let waiter = Task { try await awaitCancellable(slow) }
        try await Task.sleep(nanoseconds: 50_000_000)
        let t0 = Date()
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        #expect(Date().timeIntervalSince(t0) < 0.3)
        #expect(try await slow.value == 7 && finished.withLock { $0 })
        #expect(try await awaitCancellable(slow) == 7)
    }
}

/// A back end that behaves like Cohere: no Whisper scores, automatic partials in another script are
/// returned empty, and finals carry the recheck result.
final class CohereLikeTranscriber: SpeechTranscriber, @unchecked Sendable {
    let finalText: String
    let finalLanguage: String
    let calls = Mutex<[(partial: Bool, language: String?)]>([])

    init(finalText: String, finalLanguage: String) {
        self.finalText = finalText
        self.finalLanguage = finalLanguage
    }

    func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult? {
        calls.withLock { $0.append((partial, language)) }
        try? await Task.sleep(nanoseconds: 5_000_000)
        if let language { return TranscriptResult(text: finalText, language: language, detectionTrusted: true) }
        if partial { return TranscriptResult(text: "", language: "en", otherLanguage: true) }
        return TranscriptResult(text: finalText, language: finalLanguage, dualDecoded: true, otherLanguage: true)
    }
}

@Suite("Recognizer with a Cohere-like back end")
struct CohereStreamingTests {
    static func utterance() -> [Float] {
        var seed: UInt64 = 3
        let vocab = ["a", "b"]
        return WordAudio.noise(8_000, seed: &seed) + WordAudio.render(["a", "b", "a", "b", "a", "b"], vocabulary: vocab, seed: &seed)
            + WordAudio.noise(24_000, seed: &seed)
    }

    @Test func otherScriptPartialsAreHiddenAndTheRecheckedFinalIsShown() async throws {
        let back = CohereLikeTranscriber(finalText: "네.", finalLanguage: "ko")
        let rec = LocalRecognizer(transcriber: back)
        let log = UpdateLog()
        try await rec.start(model: .cohereNano, language: nil) { log.record($0) }
        await rec.feed(Self.utterance(), pace: 0.01)
        await rec.stop()
        #expect(log.all.filter { !$0.isFinal }.isEmpty, "\(log.all)")
        #expect(log.finals.map(\.source) == ["네."] && log.finals.first?.language == "ko")
        let d = await rec.diagnostics
        #expect(d.otherLanguageDecodes >= 2 && d.languageRechecks == 1 && d.rejectedRechecks == 0, "\(d)")
    }

    @Test func rejectedRecheckRetractsTheRow() async throws {
        let back = CohereLikeTranscriber(finalText: "", finalLanguage: "en")
        let rec = LocalRecognizer(transcriber: back)
        let log = UpdateLog()
        try await rec.start(model: .cohereNano, language: nil) { log.record($0) }
        await rec.feed(Self.utterance())
        await rec.stop()
        #expect(log.all.isEmpty, "\(log.all)")   // nothing was ever shown, so nothing to retract
        let d = await rec.diagnostics
        #expect(d.rejectedRechecks == 1)
    }

    @Test func fixedDirectionNeverRechecks() async throws {
        let back = CohereLikeTranscriber(finalText: "네.", finalLanguage: "ko")
        let rec = LocalRecognizer(transcriber: back)
        let log = UpdateLog()
        try await rec.start(model: .cohereNano, language: "ko") { log.record($0) }
        await rec.feed(Self.utterance())
        await rec.stop()
        #expect(log.finals.map(\.source) == ["네."])
        #expect(back.calls.withLock { $0.allSatisfy { $0.language == "ko" } })
        #expect(await rec.diagnostics.languageRechecks == 0)
    }
}
