import Foundation
import Metal
import Synchronization
import whisper

/// Result of one whisper.cpp decode.
struct WhisperResult: Sendable, Equatable {
    var text: String
    var language: String
    /// Highest per-segment no-speech probability reported by whisper.cpp.
    var noSpeechProb: Float
    /// Mean probability of the emitted text tokens (0...1).
    var meanTokenProb: Float
    var decodeSeconds: Double
    var detectSeconds: Double
    /// 1 for a fixed language; EN/KO detection share otherwise (0 when both languages were decoded).
    var languageConfidence: Float = 1
    var dualDecoded = false
}

/// Abstraction over the recognizer back end so the streaming logic is testable without a model.
protocol SpeechTranscriber: AnyObject, Sendable {
    /// - Parameters:
    ///   - language: "en"/"ko" to force, nil to detect (restricted to EN/KO).
    ///   - partial: partial decodes are greedy without temperature fallback and abortable.
    func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> WhisperResult?
}

/// Cooperative cancellation for an in-flight whisper.cpp decode (checked by ggml between graph computes).
final class AbortFlag: Sendable {
    private let flag = Atomic<Bool>(false)
    func set() { flag.store(true, ordering: .relaxed) }
    var isSet: Bool { flag.load(ordering: .relaxed) }
}

/// Captures whisper.cpp/ggml log output (silenced unless `MARU_WHISPER_LOG=1`).
enum WhisperLog {
    static let lines = Mutex<[String]>([])
    static let echo = ProcessInfo.processInfo.environment["MARU_WHISPER_LOG"] == "1"

    static func install() {
        whisper_log_set({ _, text, _ in
            guard let text else { return }
            let s = String(cString: text)
            WhisperLog.lines.withLock { buf in
                buf.append(s)
                if buf.count > 2000 { buf.removeFirst(buf.count - 2000) }
            }
            if WhisperLog.echo { FileHandle.standardError.write(Data(s.utf8)) }
        }, nil)
    }

    static func drain() -> [String] { lines.withLock { b in defer { b.removeAll() }; return b } }
}

/// A loaded whisper.cpp context. All C calls run on one private serial queue
/// (whisper contexts are not thread safe), keeping blocking work off Swift's cooperative pool.
final class WhisperEngine: SpeechTranscriber, @unchecked Sendable {
    let model: LocalModel
    let loadSeconds: Double
    /// Lines from whisper.cpp's load log proving which backend/device is used.
    let backendLog: [String]
    let deviceName: String

    private let ctx: OpaquePointer
    private let queue = DispatchQueue(label: "app.maru.localkit.whisper", qos: .userInitiated)
    /// Set at process exit: aborts any in-flight decode so the context can be freed promptly.
    private let shuttingDown = AbortFlag()
    /// Only read/written on `queue` (or in deinit, when no other reference exists).
    private var freed = false
    private let threads: Int32
    private let langEN: Int
    private let langKO: Int
    private let eot: Int32

    /// Loads the model with the Metal backend. Throws (never downgrades) if the model is missing,
    /// fails to load, or whisper.cpp did not initialise a Metal device.
    static func load(_ model: LocalModel) throws -> WhisperEngine {
        guard LocalModels.installed(model) else { throw LocalKitError.modelNotInstalled(model) }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw LocalKitError.metalUnavailable("MTLCreateSystemDefaultDevice() returned nil")
        }
        WhisperLog.install()
        _ = WhisperLog.drain()
        var cparams = whisper_context_default_params()
        cparams.use_gpu = true
        cparams.flash_attn = true
        let t0 = DispatchTime.now()
        guard let ctx = whisper_init_from_file_with_params(LocalModels.path(model).path, cparams) else {
            let log = WhisperLog.drain().suffix(8).joined()
            throw LocalKitError.modelLoadFailed(model, log.isEmpty ? "whisper_init_from_file_with_params failed" : log)
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
        let log = WhisperLog.drain()
        let backend = log.filter { line in
            let l = line.lowercased()
            return l.contains("metal") || l.contains("gpu") || l.contains("flash") || l.contains("backend")
        }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let usesMetal = log.contains { $0.contains("using Metal backend") || $0.contains("ggml_metal_init") || $0.contains("MTL0") }
        guard usesMetal else {
            whisper_free(ctx)
            throw LocalKitError.metalUnavailable("whisper.cpp did not report a Metal backend")
        }
        let engine = WhisperEngine(model: model, ctx: ctx, loadSeconds: seconds, backendLog: backend, deviceName: device.name)
        EngineLifetime.register(engine)
        return engine
    }

    private init(model: LocalModel, ctx: OpaquePointer, loadSeconds: Double, backendLog: [String], deviceName: String) {
        self.model = model
        self.ctx = ctx
        self.loadSeconds = loadSeconds
        self.backendLog = backendLog
        self.deviceName = deviceName
        self.threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
        self.langEN = Int(whisper_lang_id("en"))
        self.langKO = Int(whisper_lang_id("ko"))
        self.eot = whisper_token_eot(ctx)
    }

    deinit { if !freed { whisper_free(ctx) } }

    /// Waits for the in-flight decode (aborting it), then frees the whisper context. Idempotent.
    /// Called at process exit, before ggml's static Metal-device destructor asserts that every
    /// residency set (i.e. every live context's GPU buffers) has been released.
    func shutdownBlocking() {
        shuttingDown.set()
        queue.sync {
            if !freed {
                whisper_free(ctx)
                freed = true
            }
        }
    }

    static var version: String { String(cString: whisper_version()) }
    static var systemInfo: String { String(cString: whisper_print_system_info()) }

    func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> WhisperResult? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<WhisperResult?, Error>) in
            queue.async {
                cont.resume(returning: self.runBlocking(samples, language: language, partial: partial, abort: abort))
            }
        }
    }

    /// Restricted EN/KO language identification on the first 30 s of `samples`.
    func detectLanguageBlocking(_ samples: [Float]) -> (code: String, en: Float, ko: Float)? {
        let rc = samples.withUnsafeBufferPointer { whisper_pcm_to_mel(ctx, $0.baseAddress, Int32($0.count), threads) }
        guard rc == 0 else { return nil }
        var probs = [Float](repeating: 0, count: Int(whisper_lang_max_id()) + 1)
        let id = probs.withUnsafeMutableBufferPointer { whisper_lang_auto_detect(ctx, 0, threads, $0.baseAddress) }
        guard id >= 0 else { return nil }
        let en = probs[langEN], ko = probs[langKO]
        if ProcessInfo.processInfo.environment["MARU_LANG_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("lang en=\(en) ko=\(ko) top=\(id)\n".utf8))
        }
        return (ko > en ? "ko" : "en", en, ko)
    }

    private func runBlocking(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) -> WhisperResult? {
        guard !samples.isEmpty, !freed, !shuttingDown.isSet else { return nil }
        if abort?.isSet == true { return nil }
        if let fixed = LanguageCode.normalize(language) {
            return decodeBlocking(samples, language: fixed, partial: partial, abort: abort).map {
                var r = $0; r.languageConfidence = 1; return r
            }
        }
        // EN/KO detection (one encoder pass + one decoder step), restricted to the two languages.
        let t0 = DispatchTime.now()
        let detection = detectLanguageBlocking(samples)
        let detectSeconds = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
        let en = detection?.en ?? 0, ko = detection?.ko ?? 0
        let confidence = max(en, ko) / max(en + ko, 1e-9)
        let strong = confidence >= Self.strongRatio && max(en, ko) >= Self.strongProb
        // Partials are provisional: they always take the detection's best guess (one decode),
        // so they never hold the GPU long enough to delay the final.
        if let detection, strong || partial {
            return decodeBlocking(samples, language: detection.code, partial: partial, abort: abort).map {
                var r = $0; r.detectSeconds = detectSeconds; r.languageConfidence = strong ? confidence : 0; return r
            }
        }
        // Low-confidence detection (typical for isolated short replies such as "네", where whisper's
        // EN and KO probabilities are both tiny): decode both and keep the more confident transcript.
        guard let ko1 = decodeBlocking(samples, language: "ko", partial: partial, abort: abort),
              let en1 = decodeBlocking(samples, language: "en", partial: partial, abort: abort) else { return nil }
        var best = Self.score(ko1) >= Self.score(en1) ? ko1 : en1
        if ProcessInfo.processInfo.environment["MARU_LANG_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("dual ko=\(ko1.text)|p=\(ko1.meanTokenProb)|ns=\(ko1.noSpeechProb)|s=\(Self.score(ko1)) en=\(en1.text)|p=\(en1.meanTokenProb)|ns=\(en1.noSpeechProb)|s=\(Self.score(en1))\n".utf8))
        }
        best.detectSeconds = detectSeconds
        best.decodeSeconds = ko1.decodeSeconds + en1.decodeSeconds
        best.languageConfidence = 0
        best.dualDecoded = true
        return best
    }

    /// Detection is trusted when one language has ≥ 85 % of the EN+KO mass and ≥ 0.5 absolute.
    static let strongRatio: Float = 0.85
    static let strongProb: Float = 0.5
    /// Windows shorter than this are decoded greedily without temperature fallback.
    static let noFallbackSeconds = 3.0

    /// Mean content-token probability, penalized when the script does not match the language
    /// (a KO decode of English audio tends to come out as transliterated Hangul and vice versa)
    /// and when the whole transcript is a lone letter/digit ("D", "0") — what the wrong-language
    /// decode of a one-syllable reply such as "네" typically produces.
    static func score(_ r: WhisperResult) -> Float {
        let text = TextMerge.clean(r.text)
        if text.isEmpty { return -1 }
        let hangul = TextMerge.hangulRatio(text)
        let content = text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let scriptOK = r.language == "ko" ? hangul >= 0.5 : (hangul < 0.2 && content.contains { CharacterSet.letters.contains($0) })
        let lone: Float = r.language == "en" && content.count <= 1 ? 0.4 : 1
        return r.meanTokenProb * (scriptOK ? 1 : 0.5) * lone * (1 - 0.5 * r.noSpeechProb)
    }

    private func decodeBlocking(_ samples: [Float], language code: String, partial: Bool, abort: AbortFlag?) -> WhisperResult? {
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.n_threads = threads
        p.translate = false            // transcription only, never Whisper's built-in translation
        p.no_context = true
        p.no_timestamps = true
        p.single_segment = true
        p.print_progress = false
        p.print_realtime = false
        p.print_special = false
        p.print_timestamps = false
        p.suppress_blank = true
        p.suppress_nst = true
        p.detect_language = false
        p.temperature = 0
        // Temperature fallback re-samples randomly when the mean log-prob is below -1. A one-word
        // reply such as "네" (token p ≈ 0.36) always trips it, which made the same audio come out as
        // "네." or "0." from run to run. Short windows therefore stay deterministic (greedy only).
        p.temperature_inc = partial || Double(samples.count) / 16_000 < Self.noFallbackSeconds ? 0 : 0.2
        p.greedy.best_of = partial ? 1 : 3
        // audio_ctx stays 0 (full 30 s encoder context): reducing it makes large-v3-turbo emit
        // garbage on this build (measured, see docs/LOCAL.md), and the value would also leak into
        // the next language detection because whisper.cpp keeps it in the state.
        p.audio_ctx = 0
        // Every decode is abortable at process exit; partials also by their own flag.
        let aborts = CallAbort(call: abort, engine: shuttingDown)
        p.abort_callback = { data in
            guard let data else { return false }
            return Unmanaged<CallAbort>.fromOpaque(data).takeUnretainedValue().isSet
        }
        p.abort_callback_user_data = Unmanaged.passUnretained(aborts).toOpaque()

        let t0 = DispatchTime.now()
        let rc: Int32 = withExtendedLifetime(aborts) {
            code.withCString { cLang in
                p.language = cLang
                return samples.withUnsafeBufferPointer { buf in
                    whisper_full(ctx, p, buf.baseAddress, Int32(buf.count))
                }
            }
        }
        let decodeSeconds = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
        guard rc == 0, !aborts.isSet else { return nil }

        var text = ""
        var noSpeech: Float = 0
        var probSum: Float = 0
        var probCount = 0
        let n = whisper_full_n_segments(ctx)
        for i in 0..<n {
            if let c = whisper_full_get_segment_text(ctx, i) { text += String(cString: c) }
            noSpeech = max(noSpeech, whisper_full_get_segment_no_speech_prob(ctx, i))
            let nt = whisper_full_n_tokens(ctx, i)
            for t in 0..<nt {
                let data = whisper_full_get_token_data(ctx, i, t)
                guard data.id < eot else { continue }
                // Content tokens only: punctuation tokens ("." after a one-word reply) are
                // systematically low-probability and would drown out the word itself.
                let piece = whisper_full_get_token_text(ctx, i, t).map { String(cString: $0) } ?? ""
                guard piece.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { continue }
                probSum += data.p
                probCount += 1
            }
        }
        return WhisperResult(
            text: text,
            language: code,
            noSpeechProb: noSpeech,
            meanTokenProb: probCount > 0 ? probSum / Float(probCount) : 0,
            decodeSeconds: decodeSeconds,
            detectSeconds: 0)
    }
}

/// The per-call and engine-wide abort flags checked by ggml between graph computes.
final class CallAbort: Sendable {
    let call: AbortFlag?
    let engine: AbortFlag
    init(call: AbortFlag?, engine: AbortFlag) { self.call = call; self.engine = engine }
    var isSet: Bool { engine.isSet || call?.isSet == true }
}

/// Frees every live whisper context at process exit (normal app Quit, `exit()`, end of a CLI's
/// async main), including while a decode is running. Without this, ggml's static
/// `ggml_metal_device` destructor runs first and aborts with
/// `GGML_ASSERT([rsets->data count] == 0)` (SIGABRT, exit 134) because the cached context still
/// owns Metal residency sets. The atexit hook is registered after whisper.framework's static
/// initializers, so it runs before their destructors (atexit order is LIFO).
enum EngineLifetime {
    final class Weak: @unchecked Sendable { weak var engine: WhisperEngine?; init(_ e: WhisperEngine) { engine = e } }
    private static let live = Mutex<(registered: Bool, engines: [Weak])>((false, []))

    static func register(_ engine: WhisperEngine) {
        let needsHook = live.withLock { state -> Bool in
            state.engines.removeAll { $0.engine == nil }
            state.engines.append(Weak(engine))
            defer { state.registered = true }
            return !state.registered
        }
        if needsHook {
            atexit { EngineLifetime.releaseAll() }
        }
    }

    /// Frees all live contexts now. Safe to call more than once.
    static func releaseAll() {
        let engines = live.withLock { state -> [WhisperEngine] in
            defer { state.engines.removeAll() }
            return state.engines.compactMap(\.engine)
        }
        for engine in engines { engine.shutdownBlocking() }
    }
}

/// Process-wide cache holding at most one loaded model, so stop/start is warm.
/// Switching models frees the previous context first (never two large models resident).
actor EngineCache {
    static let shared = EngineCache()
    private var engine: WhisperEngine?
    private var loading: (model: LocalModel, task: Task<WhisperEngine, Error>)?

    /// Concurrent requests for the same model share one load (e.g. prewarm racing start).
    func engine(for model: LocalModel) async throws -> WhisperEngine {
        if let engine, engine.model == model { return engine }
        if let loading {
            if loading.model == model { return try await loading.task.value }
            _ = try? await loading.task.value          // let the other load finish before switching
            if let engine, engine.model == model { return engine }
        }
        engine = nil                                    // never keep two large models resident
        let task = Task.detached(priority: .userInitiated) { try WhisperEngine.load(model) }
        loading = (model, task)
        do {
            let loaded = try await task.value
            if loading?.model == model { loading = nil }
            engine = loaded
            return loaded
        } catch {
            if loading?.model == model { loading = nil }
            throw error
        }
    }

    func cached(_ model: LocalModel) -> WhisperEngine? { engine?.model == model ? engine : nil }

    func unload() { engine = nil }
}
