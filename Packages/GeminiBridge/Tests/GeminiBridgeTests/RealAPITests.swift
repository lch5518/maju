import Foundation
import Testing
@testable import GeminiBridge

/// Opt-in checks against the real Gemini API. They run only when `GEMINI_API_KEY` or `GOOGLE_API_KEY`
/// is already set in the environment; the key is never printed and nothing else is searched.
enum RealAPI {
    static var key: String? {
        let environment = ProcessInfo.processInfo.environment
        for name in ["GEMINI_API_KEY", "GOOGLE_API_KEY"] {
            if let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { return value }
        }
        return nil
    }
}

@Suite(.serialized, .enabled(if: RealAPI.key != nil, "GEMINI_API_KEY / GOOGLE_API_KEY not set"))
struct RealAPITests {
    @Test func decisionAdoptsCanonicalTermAndKeepsCorrectWord() async throws {
        let key = try #require(RealAPI.key)
        let adopted = try await WordDecision.choose(
            key: key,
            context: "We deployed the service to Cooper Netties and scaled the pods to three replicas.",
            original: "Cooper Netties", replacements: ["Kubernetes"])
        #expect(adopted == "Kubernetes")
        let kept = try await WordDecision.choose(
            key: key,
            context: "Please book a table for three people at seven tonight.",
            original: "table", replacements: ["cable"])
        #expect(kept == nil)
    }

    @Test func liveTranslatesSynthesizedEnglishSpeech() async throws {
        let key = try #require(RealAPI.key)
        let samples = try synthesize("Do you have two rooms? I do not need breakfast.")
        let interpreter = LiveInterpreter()
        let recorder = Recorder()
        try await interpreter.start(key: key, language: "en", onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
        var index = 0
        while index < samples.count {
            let end = min(index + 1600, samples.count)
            await interpreter.push(Array(samples[index..<end]))
            index = end
            try await Task.sleep(for: .milliseconds(100)) // real-time pacing like a microphone
        }
        for _ in 0..<30 {
            await interpreter.push(Array(repeating: 0, count: 1600))
            try await Task.sleep(for: .milliseconds(100))
        }
        await eventually(timeout: .seconds(20)) { recorder.rows.contains { $0.isFinal && !$0.translation.isEmpty } }
        await interpreter.stop()
        let rows = recorder.rows
        #expect(!rows.isEmpty)
        #expect(rows.contains { LanguageCode.detect($0.translation) == "ko" })
        #expect(rows.contains { !$0.source.isEmpty })
        #expect(recorder.statusTexts.allSatisfy { !$0.contains(key) })
    }

    /// Mono 16 kHz Float32 speech from the system voice (macOS `say`), written to a private temp directory.
    private func synthesize(_ text: String) throws -> [Float] {
        let directory = FileManager.default.temporaryDirectory.appending(path: "geminibridge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "speech.wav")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-o", file.path, "--file-format=WAVE", "--data-format=LEI16@16000", text]
        try process.run()
        process.waitUntilExit()
        let data = try Data(contentsOf: file)
        guard let marker = data.range(of: Data("data".utf8)) else { return [] }
        let start = marker.upperBound + 4
        return stride(from: start, to: data.count - 1, by: 2).map {
            Float(Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8)) / 32768
        }
    }
}
