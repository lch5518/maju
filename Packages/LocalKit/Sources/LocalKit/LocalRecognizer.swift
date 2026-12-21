import Foundation

/// Offline streaming speech recognizer fed by pushed 16 kHz mono Float32 microphone audio. The back end
/// is whisper.cpp large-v3-turbo (or its q5_0 quantization) on the Metal GPU, or Cohere Transcribe 2.0 /
/// 2.0 Nano on Core ML; the segmentation, partial/final contract and backlog bounds are the same.
///
/// Caption contract (what the UI sees):
/// - Each uninterrupted utterance has ONE stable `id`. Partials (`isFinal == false`) carry the
///   cumulative text so far and replace the previous row for that id; exactly one final
///   (`isFinal == true`) follows when the VAD endpoint (800 ms of silence) is reached or on `stop()`.
/// - A final with an empty `source` retracts the partial row (the audio was not speech).
/// - `language` is "en"/"ko", the transcription language. The recognizer never translates. A Cohere
///   automatic transcript in another language is not shown (partials) or is re-decoded as EN/KO (finals,
///   see `CohereEngine`).
///
/// Internals:
/// - Energy VAD (adaptive noise floor, 400 ms pre-roll, conservative 800 ms endpoint).
/// - Partials re-decode the growing window about every 0.5 s (only the newest is kept).
/// - Speech longer than 18 s without an endpoint is cut at the quietest recent point into
///   internal sliding windows that overlap by 1 s; each window's decode is merged into the same
///   external utterance with boundary-only de-duplication (natural repeats are preserved).
///   As a memory/latency safety cap, an external utterance is finalized after 120 s of audio.
/// - `push` never waits for the GPU. Window decodes are FIFO and bounded to
///   `maxPendingFinalSeconds` of audio; partials are skipped while any window decode is queued.
/// - `stop()` finalizes speech in progress, drains queued decodes, and returns; no callback is
///   delivered after it returns. The loaded model stays cached for a warm restart and is
///   released automatically at process exit.
public actor LocalRecognizer {
    /// Controls how long or rapid continuous speech is broken into caption turns.
    public enum TurnSegmentation: Sendable, Equatable {
        /// Keeps uninterrupted speech in a single caption row across 18 s sliding windows (up to 120 s)
        /// unless the detected language changes. Used by long-monologue benchmarks.
        case continuous
        /// Tuned for live face-to-face and multi-speaker interpretation: closes turns on brief pauses
        /// once an utterance is long enough, rotates nonstop speech into fresh caption rows by ~7–10 s
        /// or when live text grows long, and keeps auto language detection responsive across speakers.
        case conversational
    }

    package struct Config: Sendable {
        package init() {}
        var segmenter = SegmenterConfig()
        /// Bound on queued-but-undecoded window audio; oldest pending windows beyond it are dropped.
        var maxPendingFinalSeconds: Double = 60
        /// Safety cap: an external utterance is finalized once it spans this much audio.
        var maxExternalUtteranceSeconds: Double = 120
        /// Auto mode: a detection made on at least this much audio is reused for later decodes (Whisper).
        var minDetectionSeconds: Double = 1.0
        /// Early turn break (0 = disabled): when live text reaches this length at sentence-ending punctuation.
        var sentenceBreakCharacters: Int = 0
        /// Early turn break (0 = disabled): when live text reaches this length even without punctuation.
        var hardBreakCharacters: Int = 0
        /// Minimum new audio in the current window before a text-length early break can fire.
        var breakMinSeconds: Double = 4.0

        package static var conversational: Config {
            var c = Config()
            c.segmenter.endpointSilenceSeconds = 0.8
            c.segmenter.softEndpointAfterSeconds = 5.5
            c.segmenter.softEndpointSilenceSeconds = 0.36
            c.segmenter.maxUtteranceSeconds = 10.0
            c.segmenter.splitSearchSeconds = 3.0
            c.segmenter.overlapSeconds = 1.0
            c.maxExternalUtteranceSeconds = 7.0
            c.sentenceBreakCharacters = 110
            c.hardBreakCharacters = 170
            c.breakMinSeconds = 4.0
            return c
        }
    }

    /// Counters for diagnostics/benchmarks.
    package struct Stats: Sendable {
        package var partialDecodes = 0
        package var windowDecodes = 0
        package var abortedPartials = 0
        package var droppedWindows = 0
        package var discardedUtterances = 0
        package var suppressedHallucinations = 0
        package var dedupedWords = 0
        package var dualLanguageDecodes = 0
        package var lastDecodeSeconds = 0.0
        package var lastDetectSeconds = 0.0
        /// Cohere: automatic transcripts in neither English nor Korean (partials skipped + finals rechecked).
        package var otherLanguageDecodes = 0
        /// Cohere: finals re-decoded with EN and KO fixed, and how many of those were dropped (neither plausible).
        package var languageRechecks = 0
        package var rejectedRechecks = 0
        /// Longest single decode (seconds), partial or final.
        package var maxDecodeSeconds = 0.0
    }

    private enum Job {
        /// Decode one window. `closes` = emit the external final afterwards (endpoint/flush).
        case decode(Utterance, closes: Bool)
        /// Emit the external final for `window`'s utterance without decoding (its last window was
        /// discarded as non-speech or dropped by the backlog bound).
        case close(UUID)
    }

    private struct PartialJob {
        let window: UUID
        let samples: [Float]
        let continuationOf: UUID?
        let overlapSamples: Int
        let session: Int
    }

    /// Per external utterance: committed text of completed windows, last emitted text, audio length.
    private struct External {
        var committed = ""
        var lastEmitted: String?
        var language: String?
        var audioSeconds = 0.0
    }

    private let config: Config
    private let injected: SpeechTranscriber?
    private var transcriber: SpeechTranscriber?
    private var segmenter: Segmenter?
    private var onUpdate: (@Sendable (LocalUpdate) -> Void)?
    private var fixedLanguage: String?
    private var languagePair: (String, String) = ("en", "ko")
    private var activeModel: LocalModel = .default
    private var running = false
    private var session = 0

    private var jobs: [Job] = []
    private var pendingPartial: PartialJob?
    private var worker: Task<Void, Never>?
    private var wake: CheckedContinuation<Void, Never>?
    private var draining = false
    private var inflightPartialAbort: AbortFlag?

    /// internal window id → external utterance id
    private var externalOf: [UUID: UUID] = [:]
    private var externals: [UUID: External] = [:]
    /// Windows whose split decode must also close their external utterance (safety cap).
    private var capClosing: Set<UUID> = []
    /// Windows with a queued final decode (late partials for them are dropped).
    private var finalized: Set<UUID> = []
    /// Final text + speaking rate of recent windows, for overlap de-duplication of the next one.
    private var windowText: [UUID: (text: String, wordsPerSecond: Double)] = [:]
    /// Trusted EN/KO detection per window (auto mode).
    private var detected: [UUID: String] = [:]
    private var stats = Stats()

    public init(segmentation: TurnSegmentation = .continuous) {
        self.config = segmentation == .conversational ? .conversational : Config()
        self.injected = nil
    }

    /// Bench initializer: real whisper back end with custom tunables.
    package init(config: Config) {
        self.config = config
        self.injected = nil
    }

    /// Test initializer with an injected back end and tunables.
    init(transcriber: SpeechTranscriber, config: Config = Config()) {
        self.config = config
        self.injected = transcriber
    }

    /// Loads `model` on the Metal GPU and starts accepting audio. Throws
    /// `LocalKitError.modelNotInstalled` if that exact model is not installed — LocalKit never
    /// falls back to the other model (or to the CPU).
    public func start(model: LocalModel, language: String?, onUpdate: @escaping @Sendable (LocalUpdate) -> Void) async throws {
        try await start(model: model, language: language, pair: ("en", "ko"), onUpdate: onUpdate)
    }

    /// Starts accepting audio for an arbitrary supported language pair `(first, second)`.
    /// When `language` is nil, automatic detection chooses between `pair.0` and `pair.1`.
    public func start(model: LocalModel, language: String?, pair: (String, String),
                      onUpdate: @escaping @Sendable (LocalUpdate) -> Void) async throws {
        if running { await stop() }
        guard let a = LanguageCode.normalize(pair.0), model.supports(language: a) else {
            throw LocalKitError.unsupportedLanguage(pair.0)
        }
        guard let b = LanguageCode.normalize(pair.1), model.supports(language: b) else {
            throw LocalKitError.unsupportedLanguage(pair.1)
        }
        var fixed: String?
        if let language {
            guard let normalized = LanguageCode.normalize(language), model.supports(language: normalized) else {
                throw LocalKitError.unsupportedLanguage(language)
            }
            fixed = normalized
        }
        let backend: SpeechTranscriber
        if let injected {
            backend = injected
        } else {
            backend = try await EngineCache.shared.engine(for: model)
        }
        session += 1
        activeModel = model
        transcriber = backend
        segmenter = Segmenter(config: config.segmenter)
        fixedLanguage = fixed
        languagePair = (a, b == a ? LanguageCode.other(a) : b)
        self.onUpdate = onUpdate
        jobs.removeAll()
        pendingPartial = nil
        externalOf.removeAll()
        externals.removeAll()
        capClosing.removeAll()
        finalized.removeAll()
        windowText.removeAll()
        detected.removeAll()
        stats = Stats()
        draining = false
        running = true
        let s = session
        worker = Task { [weak self] in await self?.workLoop(session: s) }
    }

    /// Appends microphone audio (mono, 16 kHz, Float32, in capture order). Returns without
    /// waiting for recognition.
    public func push(_ samples: [Float]) async {
        guard running, !draining, var seg = segmenter else { return }
        let events = seg.push(samples)
        segmenter = seg
        handle(events)
    }

    /// Fixes the transcription language from the next decode on; nil = auto detection within the active pair.
    public func setLanguage(_ language: String?) async {
        fixedLanguage = LanguageCode.normalize(language)
    }

    /// Updates both the fixed language (or nil for auto) and the candidate language pair mid-session.
    public func setLanguages(fixed language: String?, pair: (String, String)) async {
        if let a = LanguageCode.normalize(pair.0), let b = LanguageCode.normalize(pair.1),
           a != b, activeModel.supports(language: a), activeModel.supports(language: b) {
            if languagePair != (a, b) {
                languagePair = (a, b)
                detected.removeAll()
            }
        }
        if let language, let norm = LanguageCode.normalize(language), activeModel.supports(language: norm) {
            fixedLanguage = norm
        } else {
            fixedLanguage = nil
        }
    }

    /// Finalizes speech in progress, waits for queued decodes, then stops delivering updates.
    public func stop() async {
        guard running else { return }
        if var seg = segmenter {
            let events = seg.flush()
            segmenter = seg
            handle(events)
        }
        draining = true
        pendingPartial = nil
        inflightPartialAbort?.set()
        signal()
        await worker?.value
        worker = nil
        running = false
        segmenter = nil
        onUpdate = nil
        transcriber = nil
        session += 1
    }

    // MARK: - Diagnostics (package-internal: bench + tests)

    package var noiseFloorDB: Float { segmenter?.noiseFloorDB ?? -90 }
    package var currentStats: Stats { stats }

    /// Counters of the current (or last) session — no text, for diagnostics and benchmarks.
    public struct Diagnostics: Sendable, Equatable {
        public let partialDecodes: Int
        public let windowDecodes: Int
        public let abortedPartials: Int
        /// Window decodes dropped by the backlog bound (their audio was never transcribed).
        public let droppedWindows: Int
        public let discardedUtterances: Int
        public let suppressedHallucinations: Int
        public let otherLanguageDecodes: Int
        public let languageRechecks: Int
        public let rejectedRechecks: Int
        public let dualLanguageDecodes: Int
        public let maxDecodeSeconds: Double
    }

    public var diagnostics: Diagnostics {
        Diagnostics(partialDecodes: stats.partialDecodes, windowDecodes: stats.windowDecodes,
                    abortedPartials: stats.abortedPartials, droppedWindows: stats.droppedWindows,
                    discardedUtterances: stats.discardedUtterances, suppressedHallucinations: stats.suppressedHallucinations,
                    otherLanguageDecodes: stats.otherLanguageDecodes, languageRechecks: stats.languageRechecks,
                    rejectedRechecks: stats.rejectedRechecks, dualLanguageDecodes: stats.dualLanguageDecodes,
                    maxDecodeSeconds: stats.maxDecodeSeconds)
    }

    // MARK: - Event handling

    private func handle(_ events: [SegmenterEvent], forceRotate: Bool = false) {
        for event in events {
            switch event {
            case .started(let id, let continuationOf):
                if let prev = continuationOf, let ext = externalOf[prev] {
                    // Never carry a locked auto-detected language across split boundaries so a
                    // speaker or language switch in fast/multi-speaker speech is picked up promptly.
                    if forceRotate || (externals[ext]?.audioSeconds ?? 0) >= config.maxExternalUtteranceSeconds {
                        capClosing.insert(prev)           // previous window's decode closes `ext`
                        externalOf[id] = id
                        externals[id] = External()
                    } else {
                        externalOf[id] = ext
                    }
                } else {
                    externalOf[id] = id
                    externals[id] = External()
                }
            case .partial(let id, let samples, let continuationOf, let overlap):
                guard jobs.isEmpty, !draining else { continue }  // window decodes first; partials are best-effort
                pendingPartial = PartialJob(window: id, samples: samples, continuationOf: continuationOf,
                                            overlapSamples: overlap, session: session)
                signal()
            case .final(let u):
                finalized.insert(u.id)
                if pendingPartial?.window == u.id { pendingPartial = nil }
                inflightPartialAbort?.set()
                if let ext = externalOf[u.id] {
                    let rate = Double(config.segmenter.sampleRate)
                    externals[ext]?.audioSeconds += Double(u.samples.count - u.overlapSamples) / rate
                }
                jobs.append(.decode(u, closes: u.reason != .split))
                enforceBacklog()
                signal()
            case .discarded(let id):
                stats.discardedUtterances += 1
                finalized.insert(id)
                if pendingPartial?.window == id { pendingPartial = nil }
                jobs.append(.close(id))
                signal()
            }
        }
    }

    private func enforceBacklog() {
        let rate = Double(config.segmenter.sampleRate)
        func pendingSeconds() -> Double {
            jobs.reduce(0.0) { sum, job in
                if case .decode(let u, _) = job { return sum + Double(u.samples.count) / rate }
                return sum
            }
        }
        while pendingSeconds() > config.maxPendingFinalSeconds,
              let index = jobs.firstIndex(where: { if case .decode = $0 { return true } else { return false } }),
              jobs.count > 1 {
            guard case .decode(let u, let closes) = jobs[index] else { break }
            stats.droppedWindows += 1
            // A dropped closing (or cap-closing) window still has to close its external utterance.
            if closes || capClosing.remove(u.id) != nil { jobs[index] = .close(u.id) } else { jobs.remove(at: index) }
        }
    }

    private func signal() {
        if let w = wake { wake = nil; w.resume() }
    }

    private func emit(_ update: LocalUpdate) {
        onUpdate?(update)
    }

    // MARK: - Worker

    private func workLoop(session s: Int) async {
        while session == s {
            if !jobs.isEmpty {
                let job = jobs.removeFirst()
                switch job {
                case .decode(let u, let closes): await runWindow(u, closes: closes)
                case .close(let window): closeExternal(forWindow: window)
                }
                continue
            }
            if let job = pendingPartial {
                pendingPartial = nil
                await runPartial(job)
                continue
            }
            if draining { return }
            await withCheckedContinuation { wake = $0 }
        }
    }

    private func languageHint(for window: UUID) -> String? {
        fixedLanguage ?? detected[window]
    }

    private func remember(_ result: TranscriptResult, window: UUID, seconds: Double, partial: Bool) {
        stats.lastDecodeSeconds = result.decodeSeconds
        stats.lastDetectSeconds = result.detectSeconds
        stats.maxDecodeSeconds = max(stats.maxDecodeSeconds, result.decodeSeconds + result.detectSeconds)
        if result.dualDecoded { stats.dualLanguageDecodes += 1 }
        if result.otherLanguage {
            stats.otherLanguageDecodes += 1
            if !partial {
                stats.languageRechecks += 1
                if TextMerge.clean(result.text).isEmpty { stats.rejectedRechecks += 1 }
            }
        }
        // Whisper caches its language detection per window to skip repeated detect passes.
        // Cohere detects language inside its single decode at zero extra cost, so keep it unlocked
        // in auto mode so fast multi-speaker language switches aren't forced into the first language.
        if fixedLanguage == nil, activeModel.family != .cohere, detected[window] == nil,
           result.detectionTrusted, seconds >= config.minDetectionSeconds {
            detected[window] = result.language
        }
    }

    private func runPartial(_ job: PartialJob) async {
        guard let transcriber, job.session == session, !finalized.contains(job.window),
              let ext = externalOf[job.window] else { return }
        let rate = Double(config.segmenter.sampleRate)
        let seconds = Double(job.samples.count) / rate
        let newSeconds = Double(job.samples.count - job.overlapSamples) / rate
        let abort = AbortFlag()
        inflightPartialAbort = abort
        let result = try? await transcriber.transcribe(job.samples, language: languageHint(for: job.window),
                                                       pair: languagePair, partial: true, abort: abort)
        inflightPartialAbort = nil
        stats.partialDecodes += 1
        guard let result, !abort.isSet else { stats.abortedPartials += 1; return }
        remember(result, window: job.window, seconds: seconds, partial: true)
        guard job.session == session, !finalized.contains(job.window), var state = externals[ext] else { return }
        var text = TextMerge.trimLoops(TextMerge.clean(result.text))
        if TextMerge.isHallucination(text, scores: result.whisper, voicedSeconds: seconds) {
            return
        }
        text = dedupe(text, continuationOf: job.continuationOf, overlapSamples: job.overlapSamples, windowSeconds: seconds, language: result.language)
        let cumulative = TextMerge.join(state.committed, text, language: result.language)
        guard !cumulative.isEmpty else { return }
        // Don't visually mix a new language onto a previous language's committed text on a partial;
        // let the window split finalize the previous row cleanly first.
        if fixedLanguage == nil, !state.committed.isEmpty, let prevLang = state.language, prevLang != result.language {
            return
        }
        if cumulative != state.lastEmitted {
            state.lastEmitted = cumulative
            state.language = result.language
            externals[ext] = state
            emit(LocalUpdate(id: ext, source: cumulative, language: result.language, isFinal: false))
        }
        maybeBreakLongTurn(window: job.window, text: cumulative, newSeconds: newSeconds)
    }

    private func maybeBreakLongTurn(window: UUID, text: String, newSeconds: Double) {
        guard jobs.isEmpty, !draining, !finalized.contains(window), var seg = segmenter, seg.currentID == window else { return }
        let sentenceBreak = config.sentenceBreakCharacters > 0
            && text.count >= config.sentenceBreakCharacters
            && Self.endsSentence(text)
            && newSeconds >= config.breakMinSeconds
        let hardBreak = config.hardBreakCharacters > 0
            && text.count >= config.hardBreakCharacters
            && newSeconds >= max(config.breakMinSeconds, 4.5)
        guard sentenceBreak || hardBreak else { return }
        let minSec = sentenceBreak ? config.breakMinSeconds : max(config.breakMinSeconds, 4.5)
        let search = sentenceBreak ? 1.6 : 2.5
        let events = seg.splitCurrentIfLongerThan(minSec, searchSeconds: search)
        guard !events.isEmpty else { return }
        segmenter = seg
        handle(events, forceRotate: true)
    }

    static func endsSentence(_ text: String) -> Bool {
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "」", "』", "》", "】"]
        let enders: Set<Character> = [".", "?", "!", "。", "？", "！", "…", "؟", "।"]
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = trimmed.last, closers.contains(last) { trimmed.removeLast() }
        guard let last = trimmed.last, enders.contains(last) else { return false }
        return true
    }

    private func runWindow(_ u: Utterance, closes: Bool) async {
        guard let transcriber, let ext = externalOf[u.id] else { return }
        let rate = Double(config.segmenter.sampleRate)
        let seconds = Double(u.samples.count) / rate
        let result = try? await transcriber.transcribe(u.samples, language: languageHint(for: u.id),
                                                       pair: languagePair, partial: false, abort: nil)
        stats.windowDecodes += 1
        var text = ""
        var language = externals[ext]?.language ?? fixedLanguage ?? languagePair.0
        if let result {
            remember(result, window: u.id, seconds: seconds, partial: false)
            language = result.language
            text = TextMerge.trimLoops(TextMerge.clean(result.text))
            if TextMerge.isHallucination(text, scores: result.whisper, voicedSeconds: u.voicedSeconds) {
                if !text.isEmpty { stats.suppressedHallucinations += 1 }
                text = ""
            }
            text = dedupe(text, continuationOf: u.continuationOf, overlapSamples: u.overlapSamples, windowSeconds: seconds, language: language)
        }
        let speech = max(0.5, seconds - Double(u.overlapSamples) / rate)
        windowText[u.id] = (text, Double(TextMerge.tokens(text).count) / speech)
        if let prev = u.continuationOf {
            windowText[prev] = nil
            detected[prev] = nil
        }

        var targetExt = ext
        guard var state = externals[ext] else { return }
        // If auto mode detected a different language on a continuation split window, close the
        // previous language's caption row cleanly and start a fresh row for the new language.
        if fixedLanguage == nil, !text.isEmpty, !state.committed.isEmpty,
           let prevLang = state.language, prevLang != language {
            let newExt = UUID()
            var pendingWindows = Set<UUID>([u.id])
            if let curID = segmenter?.currentID { pendingWindows.insert(curID) }
            if let pID = pendingPartial?.window { pendingWindows.insert(pID) }
            for job in jobs {
                switch job {
                case .decode(let queued, _): pendingWindows.insert(queued.id)
                case .close(let wid): pendingWindows.insert(wid)
                }
            }
            for wid in pendingWindows where externalOf[wid] == ext {
                externalOf[wid] = newExt
            }
            closeExternal(ext)
            state = External(committed: "", lastEmitted: nil, language: language, audioSeconds: speech)
            externals[newExt] = state
            targetExt = newExt
        }
        state.committed = TextMerge.join(state.committed, text, language: language)
        if !text.isEmpty { state.language = language }
        externals[targetExt] = state
        if closes || capClosing.remove(u.id) != nil {
            closeExternal(targetExt)
            windowText[u.id] = closes ? nil : windowText[u.id]
            if closes { detected[u.id] = nil }
        } else if !state.committed.isEmpty, state.committed != state.lastEmitted {
            // Internal split: the caption row keeps its id and grows; no final yet.
            externals[targetExt]?.lastEmitted = state.committed
            emit(LocalUpdate(id: targetExt, source: state.committed, language: state.language ?? language, isFinal: false))
        }
    }

    /// Emits the single final for an external utterance (cumulative text, or "" to retract).
    private func closeExternal(forWindow window: UUID) {
        guard let ext = externalOf[window] else { return }
        closeExternal(ext)
    }

    private func closeExternal(_ ext: UUID) {
        guard let state = externals.removeValue(forKey: ext) else { return }
        for (window, e) in externalOf where e == ext { externalOf[window] = nil; finalized.remove(window) }
        if !state.committed.isEmpty || state.lastEmitted != nil {
            emit(LocalUpdate(id: ext, source: state.committed, language: state.language ?? fixedLanguage ?? languagePair.0, isFinal: true))
        }
    }

    /// Boundary de-duplication for a continuation window. The expected number of re-transcribed
    /// words is the overlap duration × this window's own speaking rate (continuous speech, no
    /// pre-roll) + ½ word for a clipped first word; it only arbitrates between candidate overlaps
    /// that *all* match textually (repetition right at the boundary).
    private func dedupe(_ text: String, continuationOf: UUID?, overlapSamples: Int, windowSeconds: Double, language: String) -> String {
        guard let prev = continuationOf, let previous = windowText[prev], !previous.text.isEmpty, overlapSamples > 0 else { return text }
        let overlapSeconds = Double(overlapSamples) / Double(config.segmenter.sampleRate)
        let ceiling = language == "ko" ? 3.5 : 4.5
        let maxWords = Int((overlapSeconds * ceiling).rounded(.up)) + 2
        let words = TextMerge.tokens(text).count
        let rate = words >= 4 && windowSeconds > overlapSeconds ? Double(words) / windowSeconds : previous.wordsPerSecond
        let result = TextMerge.removeOverlap(previous: previous.text, next: text, maxWords: maxWords,
                                             expectedWords: overlapSeconds * rate + 0.5)
        let removed = TextMerge.tokens(text).count - TextMerge.tokens(result).count
        if removed > 0 { stats.dedupedWords += removed }
        return result
    }
}
