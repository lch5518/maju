import Foundation

/// One caption row: what was heard (`source`) and its translation. Rows are keyed by `id`; a later update
/// with the same `id` replaces the row. `isFinal` becomes true once the translation is complete and a short
/// grace period for late input transcription has passed. Rarely, a late input transcription that clearly
/// belongs to an already final row re-emits that row, again with `isFinal == true`.
public struct LiveUpdate: Sendable, Equatable {
    public let id: UUID
    public let source: String
    public let translation: String
    /// Source language of the row: "en" or "ko".
    public let language: String
    public let isFinal: Bool

    public init(id: UUID, source: String, translation: String, language: String, isFinal: Bool) {
        self.id = id
        self.source = source
        self.translation = translation
        self.language = language
        self.isFinal = isFinal
    }
}

/// Pure state machine that turns Live API events into caption rows.
///
/// Server ordering facts it is built around (Live API reference): `inputTranscription` is sent
/// independently with no ordering guarantee, `interimInputTranscription` is a frequently replaced
/// low-latency hypothesis, and `outputTranscription` for a turn arrives before `generationComplete` or
/// `interrupted`, followed by `turnComplete`. Times are seconds from an arbitrary monotonic origin;
/// stream positions are seconds of microphone audio since `start`.
struct TurnLedger {
    struct Configuration: Sendable, Equatable {
        /// Wait after `turnComplete` before marking a row final, to absorb late input transcription.
        var finalizeDelay: TimeInterval = 0.7
        /// How long after completion an outstanding row may still receive late input.
        var lateInputWindow: TimeInterval = 2.5
        /// A final input chunk this soon after the previous one continues the same row.
        var continuationWindow: TimeInterval = 1.0
        /// A row with no input or output activity for this long is closed.
        var responseTimeout: TimeInterval = 12
        /// Tolerance when comparing server audio offsets.
        var offsetTolerance: Double = 0.3
        /// Extra time after a reconnect during which re-sent audio may be re-transcribed.
        var replayGrace: TimeInterval = 3
        /// Assumed transcription latency when estimating where an utterance began without offsets.
        var startLookback: Double = 3
        /// Audio re-sent after a reconnect when no row is open (speech that produced no event yet).
        var quietResend: Double = 2
        var maxTurns: Int = 32
        var maxTextLength: Int = 4000
    }

    struct Turn {
        let id: UUID
        var fixedLanguage: String?
        var detectedLanguage: String?
        var baseSource = ""
        var baseTranslation = ""
        var committed = ""
        var provisional = ""
        var translation = ""
        var outputStarted = false
        var responseComplete = false
        var responseCompletedAt: TimeInterval?
        var lastOutputAt: TimeInterval?
        var lastInputAt: TimeInterval?
        var finalEmitted = false
        var createdAt: TimeInterval
        var spanStart: Double?
        var spanEnd: Double?
        var estimatedStart: Double?
        var resumePending = false
        var lastEmitted: LiveUpdate?

        var source: String {
            let fresh: String
            if committed.isEmpty { fresh = provisional }
            else if provisional.isEmpty { fresh = committed }
            else { fresh = TextMerge.join(committed, provisional) }
            return TextMerge.display(TextMerge.compose(base: baseSource, fresh: fresh))
        }

        var translationText: String {
            TextMerge.display(TextMerge.compose(base: baseTranslation, fresh: translation))
        }

        var hasContent: Bool { !source.isEmpty || !translationText.isEmpty }
        var lastActivity: TimeInterval { max(createdAt, lastInputAt ?? 0, lastOutputAt ?? 0) }
    }

    struct ReplayGuard {
        var until: TimeInterval
        var resentEnd: Double
        var recentSources: [String]
    }

    var configuration: Configuration
    private(set) var turns: [Turn] = []
    private(set) var direction: String?
    private(set) var pair: (String, String)
    /// Stream position (seconds) of audio already handed to the active connection.
    var sentPosition: Double = 0
    private(set) var streamBase: Double = 0
    private var pendingInterruptTurnComplete = false
    private var lastQuiescentPosition: Double?
    private var recentFinalSources: [String] = []
    private var replayGuard: ReplayGuard?

    init(configuration: Configuration = Configuration(), direction: String? = nil, pair: (String, String) = ("en", "ko")) {
        self.configuration = configuration
        self.direction = direction
        self.pair = pair
    }

    // MARK: Queries

    var hasActiveResponse: Bool { turns.contains { $0.outputStarted && !$0.responseComplete } }

    /// Rows that still expect a translation (used for a bounded wait on stop).
    var hasPendingResponse: Bool {
        turns.contains { !$0.responseComplete && !$0.finalEmitted && $0.hasContent }
    }

    func nextDeadline() -> TimeInterval? {
        var deadline: TimeInterval?
        for turn in turns where !turn.finalEmitted {
            let candidate: TimeInterval
            if turn.responseComplete, let done = turn.responseCompletedAt {
                candidate = done + configuration.finalizeDelay
            } else {
                candidate = turn.lastActivity + configuration.responseTimeout
            }
            deadline = min(deadline ?? candidate, candidate)
        }
        return deadline
    }

    /// Stream position from which audio should be re-sent on a new connection.
    func resendStart() -> Double {
        let open = turns.filter { !$0.finalEmitted && !$0.responseComplete && ($0.hasContent || $0.lastInputAt != nil) }
        if let earliest = open.compactMap({ $0.spanStart ?? $0.estimatedStart }).min() {
            return max(0, earliest - configuration.offsetTolerance)
        }
        return max(lastQuiescentPosition ?? 0, sentPosition - configuration.quietResend, 0)
    }

    // MARK: Events

    mutating func input(text: String, isFinal: Bool, languageCode: String?,
                        startOffset: Double?, endOffset: Double?, now: TimeInterval) -> [LiveUpdate] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let start = startOffset.map { streamBase + $0 }
        let end = endOffset.map { streamBase + $0 }
        if isReplay(text, end: end, now: now) { return [] }

        let index = targetForInput(isFinal: isFinal, start: start, now: now) ?? appendTurn(now: now, start: start)
        var turn = turns[index]
        if isFinal {
            turn.committed = TextMerge.capped(TextMerge.appendChunk(turn.committed, text), limit: configuration.maxTextLength)
            turn.provisional = TextMerge.remainder(of: turn.provisional, afterPrefix: text) ?? ""
        } else {
            turn.provisional = TextMerge.capped(TextMerge.provisionalTail(text, committed: turn.committed),
                                                limit: configuration.maxTextLength)
        }
        if let start { turn.spanStart = min(turn.spanStart ?? start, start) }
        if let end { turn.spanEnd = max(turn.spanEnd ?? end, end) }
        if turn.estimatedStart == nil { turn.estimatedStart = start ?? max(0, sentPosition - configuration.startLookback) }
        if let code = LanguageCode.normalize(languageCode) { turn.detectedLanguage = code }
        turn.lastInputAt = now
        turns[index] = turn
        return emit(index)
    }

    mutating func output(text: String, now: TimeInterval) -> [LiveUpdate] {
        guard !text.isEmpty else { return [] }
        let index = turns.firstIndex(where: { !$0.responseComplete && !$0.finalEmitted }) ?? appendTurn(now: now, start: nil)
        var turn = turns[index]
        turn.translation = TextMerge.capped(TextMerge.appendChunk(turn.translation, text), limit: configuration.maxTextLength)
        turn.outputStarted = true
        turn.resumePending = false
        turn.lastOutputAt = now
        turns[index] = turn
        return emit(index)
    }

    /// `voiceActivity` ACTIVITY_START / ACTIVITY_END.
    mutating func activity(start isStart: Bool, offset: Double?, now: TimeInterval) {
        let position = offset.map { streamBase + $0 }
        if isStart {
            if let last = turns.indices.last, !turns[last].outputStarted, !turns[last].responseComplete, !turns[last].finalEmitted {
                // Speech resumed before the model started answering: the server keeps one turn.
                if let position, turns[last].spanStart == nil { turns[last].spanStart = position }
                turns[last].spanEnd = nil
            } else {
                let index = appendTurn(now: now, start: position)
                turns[index].estimatedStart = position ?? max(0, sentPosition - 0.5)
            }
        } else if let last = turns.indices.last, let position {
            turns[last].spanEnd = max(turns[last].spanEnd ?? position, position)
        }
    }

    mutating func turnComplete(now: TimeInterval) {
        if pendingInterruptTurnComplete {
            pendingInterruptTurnComplete = false
            return
        }
        guard let index = turns.firstIndex(where: { $0.outputStarted && !$0.responseComplete }) else { return }
        completeResponse(index, now: now)
    }

    mutating func interrupted(now: TimeInterval) {
        guard let index = turns.firstIndex(where: { $0.outputStarted && !$0.responseComplete }) else { return }
        completeResponse(index, now: now)
        pendingInterruptTurnComplete = true
    }

    mutating func tick(now: TimeInterval) -> [LiveUpdate] {
        var updates: [LiveUpdate] = []
        var index = 0
        while index < turns.count {
            let turn = turns[index]
            if !turn.finalEmitted {
                if turn.responseComplete, let done = turn.responseCompletedAt, now >= done + configuration.finalizeDelay {
                    if let update = finalize(index) { updates.append(update) } else { turns.remove(at: index); continue }
                } else if !turn.responseComplete, now - turn.lastActivity >= configuration.responseTimeout {
                    turns[index].responseComplete = true
                    turns[index].responseCompletedAt = now
                    if let update = finalize(index) { updates.append(update) } else { turns.remove(at: index); continue }
                }
            }
            index += 1
        }
        prune(now: now)
        return updates
    }

    mutating func setDirection(_ newDirection: String?, pair newPair: (String, String)? = nil) -> [LiveUpdate] {
        direction = newDirection
        if let newPair { pair = newPair }
        var updates: [LiveUpdate] = []
        for index in turns.indices where !turns[index].outputStarted && !turns[index].finalEmitted {
            turns[index].fixedLanguage = newDirection
            updates += emit(index)
        }
        return updates
    }

    /// The active connection dropped. Completed rows become final; open rows keep their identity and
    /// freeze what is shown, so the re-transcription from re-sent audio replaces instead of duplicating.
    mutating func connectionLost(now: TimeInterval) -> [LiveUpdate] {
        pendingInterruptTurnComplete = false
        var updates: [LiveUpdate] = []
        var index = 0
        while index < turns.count {
            if turns[index].finalEmitted { index += 1; continue }
            if turns[index].responseComplete {
                if let update = finalize(index) { updates.append(update) } else { turns.remove(at: index); continue }
            } else if !turns[index].hasContent && turns[index].lastInputAt == nil {
                turns.remove(at: index)
                continue
            } else {
                var turn = turns[index]
                turn.baseSource = turn.source
                turn.baseTranslation = turn.translationText
                turn.committed = ""
                turn.provisional = ""
                turn.translation = ""
                turn.outputStarted = false
                turn.resumePending = true
                turn.lastInputAt = now
                turns[index] = turn
            }
            index += 1
        }
        return updates
    }

    /// A new connection is ready. `streamBase` is the stream position of its first (re-sent) sample and
    /// `resentEnd` the position already sent before the drop.
    mutating func connectionResumed(streamBase: Double, resentEnd: Double, now: TimeInterval) {
        self.streamBase = streamBase
        sentPosition = streamBase
        let resent = max(0, resentEnd - streamBase)
        guard resent > 0, !recentFinalSources.isEmpty else {
            replayGuard = nil
            return
        }
        replayGuard = ReplayGuard(until: now + resent + configuration.replayGrace,
                                  resentEnd: resentEnd,
                                  recentSources: recentFinalSources)
    }

    mutating func finalizeAll(now: TimeInterval) -> [LiveUpdate] {
        var updates: [LiveUpdate] = []
        for index in turns.indices where !turns[index].finalEmitted {
            if !turns[index].responseComplete {
                turns[index].responseComplete = true
                turns[index].responseCompletedAt = now
            }
            if let update = finalize(index) { updates.append(update) }
        }
        turns.removeAll()
        return updates
    }

    // MARK: Routing

    private func withinLateWindow(_ turn: Turn, now: TimeInterval) -> Bool {
        guard let done = turn.responseCompletedAt else { return true }
        return now - done <= configuration.lateInputWindow
    }

    /// The row has no confirmed source yet, or an interim hypothesis still awaits its final transcript.
    private func isOutstanding(_ turn: Turn, now: TimeInterval) -> Bool {
        guard withinLateWindow(turn, now: now) else { return false }
        return !turn.provisional.isEmpty || (turn.committed.isEmpty && turn.baseSource.isEmpty)
    }

    private func targetForInput(isFinal: Bool, start: Double?, now: TimeInterval) -> Int? {
        // 1. After a reconnect, re-transcribed audio belongs to the row that was open.
        if let resumed = turns.firstIndex(where: { $0.resumePending && !$0.finalEmitted }) { return resumed }

        // 2. Server offsets, when present, place the transcript exactly.
        let tolerance = configuration.offsetTolerance
        if let start, let index = turns.lastIndex(where: { ($0.spanStart ?? .infinity) <= start + tolerance }) {
            let turn = turns[index]
            let end = turn.spanEnd ?? turn.spanStart ?? start
            if start <= end + tolerance { return index }
            let lastIndex = turns.count - 1
            if index == lastIndex, !turn.outputStarted, !turn.responseComplete, !turn.finalEmitted { return index }
            if index < lastIndex, turns[lastIndex].spanStart == nil, !turns[lastIndex].finalEmitted { return lastIndex }
            return nil
        }

        // 3. Heuristics without offsets.
        guard let lastIndex = turns.indices.last else { return nil }
        let last = turns[lastIndex]
        if last.finalEmitted && !withinLateWindow(last, now: now) { return nil }
        if !last.outputStarted && !last.responseComplete {
            // A newer, still empty row (opened by ACTIVITY_START) must not steal the previous row's late final.
            if isFinal, last.lastInputAt == nil, !last.hasContent, lastIndex > 0,
               isOutstanding(turns[lastIndex - 1], now: now) {
                return lastIndex - 1
            }
            return lastIndex
        }
        // The model already answered this row: an interim hypothesis means new speech.
        guard isFinal else { return nil }
        if isOutstanding(last, now: now) { return lastIndex }
        if let previous = last.lastInputAt, now - previous <= configuration.continuationWindow,
           withinLateWindow(last, now: now) {
            return lastIndex
        }
        return nil
    }

    /// Re-sent audio after a reconnect can re-transcribe a sentence that is already final. Such text is
    /// dropped while the guard is active and the transcript lies inside the re-sent span. The same words
    /// spoken again later (or beyond the re-sent span when offsets exist) are kept as a new row.
    private mutating func isReplay(_ text: String, end: Double?, now: TimeInterval) -> Bool {
        guard let guardState = replayGuard else { return false }
        guard now <= guardState.until else {
            replayGuard = nil
            return false
        }
        if let end, end > guardState.resentEnd + configuration.offsetTolerance { return false }
        if let resumed = turns.first(where: { $0.resumePending && !$0.finalEmitted }),
           TextMerge.isContained(text, in: resumed.baseSource) {
            return false
        }
        return guardState.recentSources.contains { TextMerge.isContained(text, in: $0) }
    }

    // MARK: Bookkeeping

    private mutating func appendTurn(now: TimeInterval, start: Double?) -> Int {
        turns.append(Turn(id: UUID(), fixedLanguage: direction, createdAt: now, spanStart: start))
        if turns.count > configuration.maxTurns,
           let oldest = turns.firstIndex(where: { $0.finalEmitted }) {
            turns.remove(at: oldest)
        }
        return turns.count - 1
    }

    private mutating func completeResponse(_ index: Int, now: TimeInterval) {
        turns[index].responseComplete = true
        turns[index].responseCompletedAt = now
        if !turns.contains(where: { !$0.responseComplete && !$0.finalEmitted && $0.lastInputAt != nil }) {
            lastQuiescentPosition = sentPosition
        }
    }

    private mutating func finalize(_ index: Int) -> LiveUpdate? {
        turns[index].finalEmitted = true
        guard turns[index].hasContent else { return nil }
        let source = turns[index].source
        if !source.isEmpty {
            recentFinalSources.append(source)
            if recentFinalSources.count > 4 { recentFinalSources.removeFirst() }
        }
        return emit(index).first
    }

    private mutating func prune(now: TimeInterval) {
        turns.removeAll { turn in
            guard turn.finalEmitted, let done = turn.responseCompletedAt else { return false }
            return now - done > configuration.lateInputWindow + 1
        }
    }

    private func language(of turn: Turn) -> String {
        if let fixed = turn.fixedLanguage { return fixed }
        if let detected = turn.detectedLanguage, detected == pair.0 || detected == pair.1 { return detected }
        if let fromSource = LanguageCode.detect(turn.source, in: pair) { return fromSource }
        if let fromTranslation = LanguageCode.detect(turn.translationText, in: pair) {
            return LanguageCode.target(of: fromTranslation, in: pair)
        }
        return direction ?? pair.0
    }

    private mutating func emit(_ index: Int) -> [LiveUpdate] {
        let turn = turns[index]
        let source = turn.source
        let translation = turn.translationText
        guard !source.isEmpty || !translation.isEmpty else { return [] }
        let update = LiveUpdate(id: turn.id, source: source, translation: translation,
                                language: language(of: turn), isFinal: turn.finalEmitted)
        guard update != turn.lastEmitted else { return [] }
        turns[index].lastEmitted = update
        return [update]
    }
}
