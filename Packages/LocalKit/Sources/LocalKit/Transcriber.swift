import Foundation
import Synchronization

/// Scores that only whisper.cpp reports. Cohere's pipeline reports none, so a Cohere result carries
/// `nil` here and the Whisper-specific filters (no-speech probability, token confidence) are skipped
/// for it instead of being fed invented numbers.
struct WhisperScores: Sendable, Equatable {
    /// Highest per-segment no-speech probability reported by whisper.cpp.
    var noSpeechProb: Float
    /// Mean probability of the emitted text tokens (0...1).
    var meanTokenProb: Float
    /// 1 for a fixed language; EN/KO detection share otherwise (0 when both languages were decoded).
    var languageConfidence: Float = 1
}

/// Result of one decode by either back end.
struct TranscriptResult: Sendable, Equatable {
    var text: String
    /// "en" / "ko" — always one of the two (an engine that cannot settle EN/KO returns empty text).
    var language: String
    /// whisper.cpp's own scores; nil for Cohere.
    var whisper: WhisperScores?
    var decodeSeconds: Double
    var detectSeconds: Double
    /// The engine's language detection is reliable enough to reuse for later decodes of the utterance.
    var detectionTrusted = false
    /// Whisper decoded both EN and KO (low-confidence detection), or Cohere re-decoded a non-EN/KO
    /// automatic transcript with EN and KO fixed.
    var dualDecoded = false
    /// Cohere: the automatic transcript was in neither English nor Korean (text then holds the EN/KO
    /// recheck result, or is empty when the recheck rejected both).
    var otherLanguage = false

    init(text: String, language: String, whisper: WhisperScores? = nil, decodeSeconds: Double = 0,
         detectSeconds: Double = 0, detectionTrusted: Bool = false, dualDecoded: Bool = false, otherLanguage: Bool = false) {
        self.text = text
        self.language = language
        self.whisper = whisper
        self.decodeSeconds = decodeSeconds
        self.detectSeconds = detectSeconds
        self.detectionTrusted = detectionTrusted
        self.dualDecoded = dualDecoded
        self.otherLanguage = otherLanguage
    }
}

/// Abstraction over the recognizer back end so the streaming logic is testable without a model.
protocol SpeechTranscriber: AnyObject, Sendable {
    /// - Parameters:
    ///   - language: canonical language code to force, nil to detect between `pair`.
    ///   - partial: partial decodes are cheaper, best-effort and abortable.
    func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult?
    func transcribe(_ samples: [Float], language: String?, pair: (String, String), partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult?
}

extension SpeechTranscriber {
    func transcribe(_ samples: [Float], language: String?, pair: (String, String), partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult? {
        try await transcribe(samples, language: language, partial: partial, abort: abort)
    }
}

/// A loaded model held by `EngineCache`.
protocol LoadedEngine: SpeechTranscriber {
    var model: LocalModel { get }
    var loadSeconds: Double { get }
    /// One warm-up decode right after loading (0 if none).
    var warmupSeconds: Double { get }
    var deviceName: String { get }
    var backendLog: [String] { get }
}

/// Cooperative cancellation for an in-flight decode: whisper.cpp polls `isSet` between graph
/// computes; Cohere decodes are cancelled through `onSet` (checked between decoder steps).
final class AbortFlag: Sendable {
    private let flag = Atomic<Bool>(false)
    private let handlers = Mutex<[@Sendable () -> Void]>([])

    func set() {
        flag.store(true, ordering: .relaxed)
        for h in handlers.withLock({ hs -> [@Sendable () -> Void] in defer { hs.removeAll() }; return hs }) { h() }
    }

    var isSet: Bool { flag.load(ordering: .relaxed) }

    /// Runs `handler` when the flag is set (immediately if it already is).
    func onSet(_ handler: @escaping @Sendable () -> Void) {
        let run = handlers.withLock { hs -> Bool in
            if flag.load(ordering: .relaxed) { return true }
            hs.append(handler)
            return false
        }
        if run { handler() }
    }
}

/// Resumes a continuation at most once (a result or a cancellation, whichever comes first).
final class OnceContinuation<T: Sendable>: Sendable {
    private enum State {
        case idle
        case waiting(CheckedContinuation<T, Error>)
        case early(Result<T, Error>)
        case done
    }
    private let state = Mutex<State>(.idle)

    func set(_ c: CheckedContinuation<T, Error>) {
        let ready = state.withLock { s -> Result<T, Error>? in
            if case .early(let r) = s { s = .done; return r }
            s = .waiting(c)
            return nil
        }
        if let ready { c.resume(with: ready) }
    }

    func resume(_ r: Result<T, Error>) {
        let waiting = state.withLock { s -> CheckedContinuation<T, Error>? in
            switch s {
            case .idle: s = .early(r); return nil
            case .waiting(let c): s = .done; return c
            case .early, .done: return nil
            }
        }
        waiting?.resume(with: r)
    }
}

/// Waits for `task` but stops waiting (throwing `CancellationError`) as soon as the caller is
/// cancelled; the task itself keeps running.
func awaitCancellable<T: Sendable>(_ task: Task<T, Error>) async throws -> T {
    let once = OnceContinuation<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            once.set(c)
            Task { once.resume(await task.result) }
        }
    } onCancel: {
        once.resume(.failure(CancellationError()))
    }
}

/// Process-wide cache holding at most one loaded model, so stop/start is warm.
/// Switching models drops the cached one before the next loads (never two large models resident
/// from the cache; a recognizer that is still running keeps its own engine until it stops).
actor EngineCache {
    static let shared = EngineCache()
    private var engine: (any LoadedEngine)?
    private var loading: (model: LocalModel, task: Task<any LoadedEngine, Error>)?

    /// Concurrent requests for the same model share one load (e.g. prewarm racing start). A caller
    /// that is cancelled stops waiting at once; the load continues and is cached for the next start.
    func engine(for model: LocalModel) async throws -> any LoadedEngine {
        if let engine, engine.model == model { return engine }
        return try await awaitCancellable(loadTask(for: model))
    }

    private func loadTask(for model: LocalModel) -> Task<any LoadedEngine, Error> {
        if let loading, loading.model == model { return loading.task }
        let previous = loading?.task
        engine = nil
        let task = Task.detached(priority: .userInitiated) { () async throws -> any LoadedEngine in
            _ = await previous?.result          // one load at a time
            return try await Self.load(model)
        }
        loading = (model, task)
        Task { await self.settle(model, task) }
        return task
    }

    private func settle(_ model: LocalModel, _ task: Task<any LoadedEngine, Error>) async {
        let result = await task.result
        guard let loading, loading.task == task else { return }   // superseded: let it be released
        self.loading = nil
        if case .success(let e) = result { engine = e }
    }

    static func load(_ model: LocalModel) async throws -> any LoadedEngine {
        switch model.family {
        case .whisper: try WhisperEngine.load(model)
        case .cohere: try await CohereEngine.load(model)
        }
    }

    func cached(_ model: LocalModel) -> (any LoadedEngine)? { engine?.model == model ? engine : nil }

    /// Model currently resident in the cache or loading (diagnostics).
    var residentModel: LocalModel? { loading?.model ?? engine?.model }
    var residentEngine: (any LoadedEngine)? { engine }

    func unload() { engine = nil }
}
