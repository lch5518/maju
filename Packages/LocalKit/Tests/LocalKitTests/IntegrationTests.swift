import AVFoundation
import Foundation
import Testing
@testable import LocalKit

/// End-to-end tests on the real whisper.cpp Metal recognizer and Apple Translation.
/// They run when the turbo model is installed in ~/Library/Application Support/Maju/Models
/// (set MAJU_SKIP_INTEGRATION=1 to skip). Audio is synthesized with `say` (Samantha/Yuna)
/// straight to 16 kHz files — nothing is played aloud.
enum Integration {
    static var enabled: Bool {
        ProcessInfo.processInfo.environment["MAJU_SKIP_INTEGRATION"] == nil && LocalModels.installed(.turbo)
    }

    static let dir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("maju-localkit-tests", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static func say(_ text: String, voice: String, name: String) throws -> [Float] {
        let url = dir.appendingPathComponent("\(name)-\(voice).wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", voice, "-o", url.path, "--file-format=WAVE", "--data-format=LEF32@16000",
                           // 영어 음성은 "Maju"를 "마후"로 읽으므로 발음 표기만 바꿈 (maju-local-bench `Samples.spoken` 과 같음).
                           text.replacingOccurrences(of: "Maju", with: "Majoo")]
            try p.run()
            p.waitUntilExit()
        }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buf)
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    static func noise(_ seconds: Double, seed: inout UInt64) -> [Float] {
        WordAudio.noise(Int(seconds * 16000), seed: &seed, amplitude: 0.0015)
    }
}

@Suite("Real whisper.cpp Metal + Apple Translation", .enabled(if: Integration.enabled), .serialized)
struct IntegrationTests {
    @Test func conversationEnglishQuestionKoreanReplyAndShortNe() async throws {
        let rec = LocalRecognizer()
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: nil) { log.record($0) }
        var seed: UInt64 = 21
        let lines: [(String, String, String)] = [
            ("Hi Yuna, can we move the Maju demo to Thursday, March fifteenth at 10 a.m.?", "Samantha", "q"),
            ("네, 3월 15일 목요일 오전 10시에 마주 데모 가능합니다.", "Yuna", "reply"),
            ("네.", "Yuna", "ne"),
            ("아직 열다섯 개는 보내지 마세요.", "Yuna", "neg"),
        ]
        for (text, voice, name) in lines {
            await rec.feed(Integration.noise(0.5, seed: &seed) + (try Integration.say(text, voice: voice, name: name))
                           + Integration.noise(1.5, seed: &seed), pace: 0.02)
        }
        await rec.stop()
        let finals = log.finals
        #expect(finals.count == 4, "\(finals.map(\.source))")
        guard finals.count == 4 else { return }
        #expect(finals.map(\.language) == ["en", "ko", "ko", "ko"])
        #expect(finals[0].source.contains("Maju") && finals[0].source.contains("15") && finals[0].source.hasSuffix("?"))
        #expect(finals[1].source.contains("3월 15일") && finals[1].source.contains("오전"))
        #expect(finals[2].source.trimmingCharacters(in: .punctuationCharacters) == "네")
        #expect(finals[3].source.contains("보내지 마세요"))
        #expect(Set(log.all.map(\.id)).count == 4)

        guard await MacTranslator.installed(from: "ko", to: "en"), await MacTranslator.installed(from: "en", to: "ko") else { return }
        let q = try await MacTranslator.translate(finals[0].source, from: "en", to: "ko")
        #expect(q.contains("목요일") && q.contains("15일"))
        let ne = try await MacTranslator.translate(finals[2].source, from: "ko", to: "en")
        #expect(ne == "Yes.")
        let reply = try await MacTranslator.translate(finals[1].source, from: "ko", to: "en")
        #expect(reply.lowercased().contains("yes") && reply.contains("10"))
        let four = try await MacTranslator.translate("네 개만 보내 주세요.", from: "ko", to: "en")
        #expect(four.lowercased().contains("four"), "네 개 must stay a quantity: \(four)")
    }

    @Test func shortRepliesAreStableAcrossNoise() async throws {
        let cases: [(String, String, String?, String, String)] = [
            ("네.", "Yuna", nil, "ko", "네"), ("네네.", "Yuna", nil, "ko", "네네"), ("예.", "Yuna", nil, "ko", "예"),
            ("Yes.", "Samantha", nil, "en", "yes"), ("No.", "Samantha", nil, "en", "no"), ("네.", "Yuna", "ko", "ko", "네"),
        ]
        for (i, (text, voice, fixed, lang, expected)) in cases.enumerated() {
            let speech = try Integration.say(text, voice: voice, name: "short\(i)")
            for seed in 1...3 {
                let rec = LocalRecognizer()
                let log = UpdateLog()
                try await rec.start(model: .turbo, language: fixed) { log.record($0) }
                var s = UInt64(seed * 101 + i)
                await rec.feed(Integration.noise(0.6, seed: &s) + speech + Integration.noise(1.2, seed: &s))
                await rec.stop()
                let f = log.finals
                #expect(f.count == 1, "\(text) seed \(seed): \(f.map(\.source))")
                guard let u = f.first else { continue }
                let got = u.source.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
                #expect(u.language == lang && got == expected, "\(text) seed \(seed) fixed \(fixed ?? "auto"): [\(u.language)] \(u.source)")
            }
        }
    }

    @Test func longContinuousSpeechIsOneCaptionWithoutDuplicatedOverlap() async throws {
        let text = """
        Good morning everyone, thanks for joining the Maju planning call. First, the Orion review moved to Thursday, \
        March fifteenth, at ten a.m. Second, please do not ship the fifteen prototype units until the review is done; \
        after that we only need fifty. Third, Daniel is updating the Gemini Whisper build, and he said it is not ready yet. \
        Yuna will test the Korean captions with the local turbo model, and Min-jun will check the translation quality. \
        Thank you, thank you all for the quick updates.
        """
        let speech = try Integration.say(text, voice: "Samantha", name: "long")
        #expect(Double(speech.count) / 16000 > 20)
        let rec = LocalRecognizer()
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: "en") { log.record($0) }
        var seed: UInt64 = 22
        await rec.feed(Integration.noise(0.5, seed: &seed) + speech + Integration.noise(1.5, seed: &seed))
        await rec.stop()
        let stats = await rec.currentStats
        #expect(stats.windowDecodes >= 2, "speech > 18 s must be split into sliding windows")
        #expect(Set(log.all.map(\.id)).count == 1)
        #expect(log.finals.count == 1)
        let final = log.finals.first?.source.lowercased() ?? ""
        for key in ["maju", "orion", "thursday", "daniel", "gemini", "yuna"] {
            #expect(final.contains(key), "missing \(key): \(final)")
        }
        // The natural repetition "Thank you, thank you all" must survive (punctuation may differ).
        #expect(final.components(separatedBy: "thank you").count - 1 >= 2, "natural repetition lost: \(final)")
        // No phrase from the window overlap appears twice in a row.
        let words = final.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        var doubled: [String] = []
        for n in 3...5 where words.count >= 2 * n {
            for i in 0...(words.count - 2 * n) where Array(words[i..<(i + n)]) == Array(words[(i + n)..<(i + 2 * n)]) {
                doubled.append(words[i..<(i + n)].joined(separator: " "))
            }
        }
        #expect(doubled.isEmpty, "duplicated overlap: \(doubled)")
    }

    @Test func silenceAndRoomNoiseProduceNoCaptions() async throws {
        let rec = LocalRecognizer()
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: nil) { log.record($0) }
        var seed: UInt64 = 23
        var audio = Integration.noise(15, seed: &seed)
        audio += [Float](repeating: 0, count: 16000 * 5)
        audio += WordAudio.noise(16000 * 10, seed: &seed, amplitude: 0.006)   // louder fan noise ≈ -50 dBFS
        await rec.feed(audio)
        await rec.stop()
        #expect(log.all.isEmpty, "\(log.all.map(\.source))")
    }

    @Test func stopWhileSpeakingDeliversFinal() async throws {
        let speech = try Integration.say("Please ask Daniel Kim if we should hold fifteen units until Thursday.", voice: "Samantha", name: "stop")
        let rec = LocalRecognizer()
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: nil) { log.record($0) }
        await rec.feed(Array(speech.prefix(speech.count * 6 / 10)), pace: 0.02)
        await rec.stop()
        let n = log.all.count
        #expect(log.finals.count == 1)
        #expect(log.finals.first?.source.contains("Daniel") == true)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(log.all.count == n, "no callbacks after stop() returns")
    }

    @Test func missingModelNeverDowngrades() async throws {
        // Point the model directory somewhere empty: start(.turbo) must throw, not use q5.
        setenv("MAJU_MODELS_DIR", FileManager.default.temporaryDirectory.appendingPathComponent("maju-empty-\(UUID())").path, 1)
        defer { unsetenv("MAJU_MODELS_DIR") }
        #expect(!LocalModels.installed(.turbo) && !LocalModels.installed(.q5))
        await EngineCache.shared.unload()
        let rec = LocalRecognizer()
        await #expect(throws: LocalKitError.modelNotInstalled(.turbo)) {
            try await rec.start(model: .turbo, language: nil) { _ in }
        }
    }
}
