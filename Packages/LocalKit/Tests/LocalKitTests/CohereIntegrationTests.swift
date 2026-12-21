import Foundation
import Testing
@testable import LocalKit

/// Real Cohere Transcribe 2.0 Nano / 2.0 (2B) through FluidAudio's CoherePipeline on Core ML.
/// Runs when the model is installed in ~/Library/Application Support/Maju/Models (set
/// MAJU_SKIP_INTEGRATION=1 to skip). Audio is synthesized with `say` straight to 16 kHz files.
enum CohereIntegration {
    static func enabled(_ m: LocalModel) -> Bool {
        ProcessInfo.processInfo.environment["MAJU_SKIP_INTEGRATION"] == nil && LocalModels.installed(m)
    }
    static var any: Bool { enabled(.cohereNano) || enabled(.cohere2B) }
    static var installed: [LocalModel] { [.cohereNano, .cohere2B].filter(enabled) }

    /// Kana / Han / accented Latin — anything Maju must never show as an EN/KO caption.
    static func hasOtherScript(_ s: String) -> Bool { ScriptGuess.classify(s) == .other }
}

@Suite("Real Cohere Transcribe (Core ML)", .enabled(if: CohereIntegration.any), .serialized)
struct CohereIntegrationTests {
    @Test(arguments: CohereIntegration.installed)
    func conversationInAutoModeIncludingIsolatedNe(model: LocalModel) async throws {
        let rec = LocalRecognizer()
        let log = UpdateLog()
        try await rec.start(model: model, language: nil) { log.record($0) }
        var seed: UInt64 = 31
        let lines: [(String, String, String)] = [
            ("Hi Yuna, can we move the Maju demo to Thursday, March fifteenth at 10 a.m.?", "Samantha", "q"),
            ("네, 3월 15일 목요일 오전 10시에 마주 데모 가능합니다.", "Yuna", "reply"),
            ("네.", "Yuna", "ne"),
            ("아직 열다섯 개는 보내지 마세요.", "Yuna", "neg"),
            ("Yes.", "Samantha", "yes"),
        ]
        for (text, voice, name) in lines {
            await rec.feed(Integration.noise(0.5, seed: &seed) + (try Integration.say(text, voice: voice, name: name))
                           + Integration.noise(1.5, seed: &seed), pace: 0.02)
        }
        await rec.stop()
        let finals = log.finals
        #expect(finals.count == 5, "\(finals.map(\.source))")
        #expect(finals.map(\.language) == ["en", "ko", "ko", "ko", "en"], "\(finals.map { "\($0.language):\($0.source)" })")
        guard finals.count == 5 else { return }
        #expect(finals[0].source.contains("Thursday") && finals[0].source.contains("15"))
        #expect(finals[1].source.contains("15") && finals[1].source.contains("목요일"))
        #expect(finals[2].source.contains("네"), "isolated 네 → \(finals[2].source)")
        #expect(finals[3].source.contains("마세요"))
        #expect(finals[4].source.lowercased().contains("yes"))
        // Nothing in another script ever reached the captions (partials included).
        #expect(!log.all.contains { CohereIntegration.hasOtherScript($0.source) }, "\(log.all.map(\.source))")
        // One row per utterance.
        #expect(Set(log.all.map(\.id)).count == 5)
        let d = await rec.diagnostics
        #expect(d.droppedWindows == 0)
    }

    @Test(arguments: CohereIntegration.installed)
    func rapidBackAndForthWithoutLongSilenceSwitchesLanguagesCleanly(model: LocalModel) async throws {
        // Real Cohere Nano/2B: continuous rapid EN → KO → EN with only 400 ms gaps (below 800 ms VAD).
        // Conversational auto-breaking must split cleanly and detect both languages instead of locking one.
        let rec = LocalRecognizer(segmentation: .conversational)
        let log = UpdateLog()
        try await rec.start(model: model, language: nil) { log.record($0) }
        var seed: UInt64 = 41
        let turn1 = try Integration.say(
            "Good morning everyone, thanks for joining the planning call today. First, we moved the review to Thursday at ten a.m.",
            voice: "Samantha", name: "rapid-en-1")
        let turn2 = try Integration.say(
            "네, 알겠습니다. 목요일 오전 열 시에 회의실에서 바로 시작하면 될 것 같고 준비 자료도 미리 공유해 두겠습니다.",
            voice: "Yuna", name: "rapid-ko-2")
        let turn3 = try Integration.say(
            "Sounds great, thank you so much.",
            voice: "Samantha", name: "rapid-en-3")
        var audio = Integration.noise(0.5, seed: &seed)
        audio += turn1 + Integration.noise(0.42, seed: &seed)
        audio += turn2 + Integration.noise(0.42, seed: &seed)
        audio += turn3 + Integration.noise(1.5, seed: &seed)
        await rec.feed(audio, pace: 0.02)
        await rec.stop()
        let finals = log.finals
        #expect(finals.count >= 3, "expected >= 3 auto-broken turns, got \(finals.count): \(finals.map { "\($0.language):\($0.source)" })")
        let langs = finals.map(\.language)
        #expect(langs.contains("en") && langs.contains("ko"), "expected both en and ko captions, got \(langs): \(finals.map(\.source))")
        #expect(langs.first == "en" && langs.last == "en", "expected en → ko → en progression, got \(langs)")
    }

    @Test(arguments: CohereIntegration.installed)
    func fixedDirectionsTranscribeInThatLanguage(model: LocalModel) async throws {
        for (language, text, voice, name, expected) in [("ko", "네.", "Yuna", "ne", "네"), ("en", "Yes.", "Samantha", "yes", "yes")] {
            let rec = LocalRecognizer()
            let log = UpdateLog()
            try await rec.start(model: model, language: language) { log.record($0) }
            var seed: UInt64 = 5
            await rec.feed(Integration.noise(0.5, seed: &seed) + (try Integration.say(text, voice: voice, name: name))
                           + Integration.noise(1.5, seed: &seed), pace: 0.02)
            await rec.stop()
            #expect(log.finals.count == 1 && log.finals.first?.language == language)
            #expect(log.finals.first?.source.lowercased().contains(expected) == true, "\(log.finals.map(\.source))")
            #expect(await rec.diagnostics.languageRechecks == 0)
        }
    }

    @Test(arguments: CohereIntegration.installed)
    func quietRoomProducesNoCaptions(model: LocalModel) async throws {
        let rec = LocalRecognizer()
        let log = UpdateLog()
        try await rec.start(model: model, language: nil) { log.record($0) }
        var seed: UInt64 = 77
        await rec.feed(Integration.noise(15, seed: &seed), pace: 0.005)
        await rec.stop()
        #expect(log.all.isEmpty, "\(log.all.map(\.source))")
    }

    /// The recheck's own greedy loop (needed for token probabilities) must transcribe exactly what
    /// `CoherePipeline.transcribe` does with the same fixed language.
    @Test func recheckLoopMatchesThePipeline() async throws {
        guard CohereIntegration.enabled(.cohereNano) else { return }
        let engine = try #require(try await EngineCache.shared.engine(for: .cohereNano) as? CohereEngine)
        for (text, voice, name) in [("네.", "Yuna", "ne"), ("Yes.", "Samantha", "yes"),
                                    ("아직 열다섯 개는 보내지 마세요.", "Yuna", "neg"),
                                    ("Please don't ship fifteen units yet.", "Samantha", "en-neg")] {
            let audio = try Integration.say(text, voice: voice, name: name)
            let choice = try engine.recheckForTests(audio)
            let ko = try #require(try await engine.transcribe(audio, language: "ko", partial: false, abort: nil))
            let en = try #require(try await engine.transcribe(audio, language: "en", partial: false, abort: nil))
            #expect(choice.korean.text == ko.text, "\(choice.korean.text) vs \(ko.text)")
            #expect(choice.english.text == en.text, "\(choice.english.text) vs \(en.text)")
        }
    }

    @Test func abortedPartialReturnsNil() async throws {
        guard CohereIntegration.enabled(.cohereNano) else { return }
        let engine = try #require(try await EngineCache.shared.engine(for: .cohereNano) as? CohereEngine)
        let audio = try Integration.say("Please don't ship fifteen units yet. We only need fifty after the Orion review.",
                                        voice: "Samantha", name: "en-neg-long")
        let flag = AbortFlag()
        flag.set()
        #expect(try await engine.transcribe(audio, language: nil, partial: true, abort: flag) == nil)
    }
}
