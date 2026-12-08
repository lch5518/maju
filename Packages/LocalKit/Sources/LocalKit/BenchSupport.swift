import Foundation

/// Package-internal hooks used by the `maru-local-bench` evidence harness (not public API).
package enum LocalBench {
    package struct EngineInfo: Sendable {
        package let model: String
        package let loadSeconds: Double
        package let device: String
        package let backendLog: [String]
        package let warmupSeconds: Double
    }

    package static var whisperVersion: String { WhisperEngine.version }
    package static var whisperSystemInfo: String { WhisperEngine.systemInfo }

    /// Loads (or reuses) the engine and reports how it was loaded.
    package static func load(_ model: LocalModel) async throws -> EngineInfo {
        let e = try await EngineCache.shared.engine(for: model)
        return EngineInfo(model: model.rawValue, loadSeconds: e.loadSeconds, device: e.deviceName, backendLog: e.backendLog,
                          warmupSeconds: e.warmupSeconds)
    }

    package static func unload() async { await EngineCache.shared.unload() }

    /// One direct decode (no streaming), for RTF measurements.
    package static func transcribe(_ model: LocalModel, samples: [Float], language: String?) async throws
        -> (text: String, language: String, decode: Double, detect: Double)?
    {
        let e = try await EngineCache.shared.engine(for: model)
        guard let r = try await e.transcribe(samples, language: language, partial: false, abort: nil) else { return nil }
        return (r.text, r.language, r.decodeSeconds, r.detectSeconds)
    }

    /// Cohere only: the EN/KO recheck on `samples` (both transcripts and the model's token probabilities).
    package static func cohereRecheck(_ model: LocalModel, samples: [Float]) async throws -> String {
        guard let e = try await EngineCache.shared.engine(for: model) as? CohereEngine else { return "not a Cohere model" }
        return try await e.recheckDescription(samples)
    }

    package static func sha256(_ url: URL) throws -> String { try LocalModels.sha256(of: url) }
    package static func verificationRecord(_ model: LocalModel) -> String? {
        (try? String(contentsOf: LocalModels.recordURL(model), encoding: .utf8))
    }
    package static func pinnedURLs(_ model: LocalModel) -> [URL] { ModelCatalog.spec(model).files.map(\.url) }
}
