import Foundation

/// Connection state shown to the user. `description` is the Korean text passed to `onStatus`.
public enum LiveStatus: Sendable, Equatable, CustomStringConvertible {
    case connecting
    case live(direction: String?)
    case reconnecting(attempt: Int, maxAttempts: Int, reason: String)
    case resumed(direction: String?, sessionKept: Bool)
    case handover
    case directionChanged(String?)
    case audioDropped(seconds: Double)
    case stopped
    case failed(reason: String)

    public var description: String {
        switch self {
        case .connecting:
            return "Gemini 4 Live 연결 중…"
        case .live(let direction):
            return "실시간 통역 중 (\(LanguageCode.directionLabel(direction)))"
        case .reconnecting(let attempt, let maxAttempts, let reason):
            return "연결 끊김 — 재연결 중 (\(attempt)/\(maxAttempts)): \(reason)"
        case .resumed(let direction, let sessionKept):
            return sessionKept
                ? "재연결됨 — 세션 이어서 통역 중 (\(LanguageCode.directionLabel(direction)))"
                : "재연결됨 — 새 세션으로 통역 중 (\(LanguageCode.directionLabel(direction)))"
        case .handover:
            return "서버 세션 교체 중…"
        case .directionChanged(let direction):
            return "통역 방향 변경: \(LanguageCode.directionLabel(direction))"
        case .audioDropped(let seconds):
            return String(format: "네트워크 지연으로 오디오 %.1f초를 건너뛰었습니다", seconds)
        case .stopped:
            return "통역 중지됨"
        case .failed(let reason):
            return "연결 실패: \(reason)"
        }
    }

    /// True for states after which the interpreter no longer runs until `start` is called again.
    public var isTerminal: Bool {
        switch self {
        case .stopped, .failed: return true
        default: return false
        }
    }
}

/// Tunables for `LiveInterpreter`. Defaults are the shipping values.
public struct LiveConfiguration: Sendable {
    public enum DirectionChange: Sendable {
        /// Send a Gemini 4 Live `contextUpdate` with the new system instruction (no audio gap).
        case contextUpdate
        /// Reconnect with the session resumption handle and a new `setup`.
        case reconnect
    }

    public var session = LiveSessionOptions()
    public var directionChange: DirectionChange = .contextUpdate
    public var connectTimeout: TimeInterval = 10
    public var setupTimeout: TimeInterval = 10
    public var maxReconnectAttempts = 6
    public var reconnectBaseDelay: TimeInterval = 0.5
    public var reconnectMaxDelay: TimeInterval = 8
    /// Microphone audio kept for re-sending after a drop and for buffering while connecting.
    public var maxBacklogSeconds: Double = 8
    /// Bounded wait on `stop()` for translations of speech already sent.
    public var stopGrace: TimeInterval = 1.0
    /// Handover starts this long before a `goAway` deadline if a translation is still streaming.
    public var goAwayMargin: TimeInterval = 1.0
    public var finalizeDelay: TimeInterval = 0.7
    public var lateInputWindow: TimeInterval = 2.5
    public var responseTimeout: TimeInterval = 12

    public init() {}

    var ledger: TurnLedger.Configuration {
        var configuration = TurnLedger.Configuration()
        configuration.finalizeDelay = finalizeDelay
        configuration.lateInputWindow = lateInputWindow
        configuration.responseTimeout = responseTimeout
        return configuration
    }
}

/// Live English↔Korean interpreter on Gemini 4 Live.
///
/// Feed mono 16 kHz Float32 microphone chunks with `push`. Audio is sent as 100 ms little-endian 16-bit
/// PCM frames. The source caption comes from `inputAudioTranscription`, the translation from
/// `outputAudioTranscription`; the model's spoken audio is dropped unread. Nothing is logged.
public actor LiveInterpreter {
    private enum Phase: Equatable { case idle, connecting, live, reconnecting, stopping, failed }

    private let configuration: LiveConfiguration
    private let transport: any LiveTransport
    private let origin = ContinuousClock.now

    private var key = ""
    private var direction: String?
    private var pair: (String, String) = ("en", "ko")
    private var onUpdate: (@Sendable (LiveUpdate) -> Void)?
    private var onStatusChange: (@Sendable (LiveStatus) -> Void)?

    private var phase: Phase = .idle
    private var session = 0
    private var generation = 0
    private var connection: (any LiveConnection)?
    private var receiveTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var handoverTask: Task<Void, Never>?
    private var pumpGeneration: Int?

    private var ledger = TurnLedger()
    private var chunker = PCMChunker()
    private var audio: AudioLog
    private var cursor: Int64 = 0
    private var resumptionHandle: String?
    private var goAwayPending = false
    /// Set when a `contextUpdate` was sent; a rejection shortly after falls back to reconnecting.
    private var contextUpdateSentAt: TimeInterval?
    private var contextUpdateRejected = false

    public init() {
        self.init(transport: URLSessionLiveTransport(), configuration: LiveConfiguration())
    }

    public init(configuration: LiveConfiguration) {
        self.init(transport: URLSessionLiveTransport(), configuration: configuration)
    }

    /// Injects a transport (for example an in-process mock server) and optional tunables.
    public init(transport: any LiveTransport, configuration: LiveConfiguration = LiveConfiguration()) {
        self.transport = transport
        self.configuration = configuration
        self.audio = AudioLog(capacitySamples: Int64(max(1, configuration.maxBacklogSeconds) * Double(PCMChunker.sampleRate)))
    }

    /// Whether a resumable session handle has been received (test hook; the handle itself stays private).
    var hasResumptionHandle: Bool { resumptionHandle != nil }

    // MARK: Public API

    /// Connects, sends `setup`, and returns after `setupComplete`. `language` is "en", "ko", or nil (auto).
    public func start(key: String, language: String?,
                      onUpdate: @escaping @Sendable (LiveUpdate) -> Void,
                      onStatus: @escaping @Sendable (String) -> Void) async throws {
        try await start(key: key, language: language, onUpdate: onUpdate, onStatusChange: { onStatus($0.description) })
    }

    /// Same as `start(key:language:onUpdate:onStatus:)` with typed status values.
    public func start(key: String, language: String?,
                      onUpdate: @escaping @Sendable (LiveUpdate) -> Void,
                      onStatusChange: @escaping @Sendable (LiveStatus) -> Void) async throws {
        try await start(key: key, language: language, pair: ("en", "ko"), onUpdate: onUpdate, onStatusChange: onStatusChange)
    }

    /// Connects and starts interpreting between `pair.0` and `pair.1` (fixed `language` or nil for auto).
    public func start(key: String, language: String?, pair: (String, String),
                      onUpdate: @escaping @Sendable (LiveUpdate) -> Void,
                      onStatusChange: @escaping @Sendable (LiveStatus) -> Void) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GeminiBridgeError.missingKey }
        guard phase == .idle || phase == .failed else { throw GeminiBridgeError.alreadyRunning }

        resetBuffers()
        self.key = trimmed
        let a = LanguageCode.normalize(pair.0) ?? "en"
        let bRaw = LanguageCode.normalize(pair.1) ?? "ko"
        let b = bRaw == a ? (a == "ko" ? "en" : "ko") : bRaw
        self.pair = (a, b)
        let norm = LanguageCode.normalize(language)
        direction = (norm == a || norm == b) ? norm : nil
        self.onUpdate = onUpdate
        self.onStatusChange = onStatusChange
        ledger = TurnLedger(configuration: configuration.ledger, direction: direction, pair: self.pair)
        session += 1
        generation += 1
        phase = .connecting
        let gen = generation
        report(.connecting)

        var lastError = GeminiBridgeError.connectionFailed("")
        for attempt in 1...2 {
            do {
                try await connect(generation: gen, isReconnect: false)
                return
            } catch {
                let mapped = (error as? GeminiBridgeError) ?? .connectionFailed(Redactor.describe(error))
                guard gen == generation, phase == .connecting else { throw GeminiBridgeError.cancelled }
                lastError = mapped
                guard mapped.isRetryable, attempt < 2 else { break }
                try? await Task.sleep(for: .seconds(configuration.reconnectBaseDelay))
                guard gen == generation, phase == .connecting else { throw GeminiBridgeError.cancelled }
            }
        }
        let safeError = lastError.redacting(key: key)
        report(.failed(reason: describe(safeError)))
        teardown()
        phase = .failed
        throw safeError
    }

    /// Appends microphone samples (mono, 16 kHz, Float32, in capture order). Never blocks on the network.
    public func push(_ samples: [Float]) async {
        guard phase == .connecting || phase == .live || phase == .reconnecting else { return }
        for chunk in chunker.append(samples) { audio.append(chunk) }
        if phase == .live { pump(generation: generation) }
    }

    /// Changes the fixed direction or switches to auto (nil) mid-session.
    public func setLanguage(_ language: String?) async {
        await setLanguages(fixed: language, pair: pair)
    }

    /// Changes both the active language pair and fixed direction mid-session.
    public func setLanguages(fixed language: String?, pair newPair: (String, String)) async {
        let a = LanguageCode.normalize(newPair.0) ?? pair.0
        let bRaw = LanguageCode.normalize(newPair.1) ?? pair.1
        let b = bRaw == a ? (a == "ko" ? "en" : "ko") : bRaw
        let normalizedPair = (a, b)
        let rawFixed = LanguageCode.normalize(language)
        let normalized = (rawFixed == a || rawFixed == b) ? rawFixed : nil
        guard normalized != direction || normalizedPair != pair else { return }
        pair = normalizedPair
        direction = normalized
        guard phase == .connecting || phase == .live || phase == .reconnecting else { return }
        deliver(ledger.setDirection(normalized, pair: normalizedPair))
        report(.directionChanged(normalized))
        guard phase == .live, let connection else { return } // a pending (re)connect sends the new setup
        let gen = generation
        let strategy = contextUpdateRejected ? .reconnect : configuration.directionChange
        switch strategy {
        case .contextUpdate:
            contextUpdateSentAt = now()
            do {
                try await connection.send(LiveWire.contextUpdate(systemInstruction: InterpreterPrompt.systemInstruction(direction: normalized, pair: normalizedPair)))
            } catch {
                await connectionFailed(generation: gen, error: error)
            }
        case .reconnect:
            restartConnection(generation: gen, planned: true)
        }
    }

    /// Ends the session. Sends the buffered tail and `audioStreamEnd`, waits for pending translations, then
    /// emits final rows. Everything before teardown shares one `stopGrace` deadline, so a stalled socket
    /// cannot hold `stop()`; teardown cancels the socket, which also completes a stalled write. No callback
    /// runs after it returns.
    public func stop() async {
        guard phase != .idle else { return }
        let current = session
        let deadline = now() + configuration.stopGrace
        if phase == .live, let connection {
            phase = .stopping
            if let tail = chunker.flush() { audio.append(tail) }
            // The single pump sends the tail in order; no second sender is started.
            pump(generation: generation)
            while session == current, phase == .stopping, now() < deadline,
                  pumpGeneration != nil || audio.next(after: cursor) != nil {
                try? await Task.sleep(for: .milliseconds(10))
            }
            if session == current, phase == .stopping, pumpGeneration == nil, audio.next(after: cursor) == nil {
                let remaining = deadline - now()
                if remaining > 0 {
                    _ = try? await withTimeout(remaining) { try await connection.send(LiveWire.audioStreamEnd()) }
                }
            }
            while session == current, phase == .stopping, ledger.hasPendingResponse, now() < deadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        guard session == current, phase != .idle else { return }
        deliver(ledger.finalizeAll(now: now()))
        report(.stopped)
        teardown()
        phase = .idle
    }

    // MARK: Connection

    private var isConnectingPhase: Bool { phase == .connecting || phase == .reconnecting }

    private func makeRequest() throws -> URLRequest {
        let endpoint = GeminiEndpoint.live
        guard let components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "wss" || scheme == "ws",
              let url = components.url else {
            throw GeminiBridgeError.invalidEndpoint
        }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    private func connect(generation gen: Int, isReconnect: Bool) async throws {
        let request = try makeRequest()
        let transport = self.transport
        let connection = try await withTimeout(configuration.connectTimeout) {
            try await transport.connect(request)
        }
        guard gen == generation, isConnectingPhase else {
            await connection.close()
            throw GeminiBridgeError.cancelled
        }
        let usedHandle = isReconnect ? resumptionHandle : nil
        do {
            try await connection.send(LiveWire.setup(systemInstruction: InterpreterPrompt.systemInstruction(direction: direction, pair: pair),
                                                     resumptionHandle: usedHandle,
                                                     options: configuration.session))
            try await withTimeout(configuration.setupTimeout) {
                try await Self.awaitSetupComplete(connection)
            }
        } catch {
            await connection.close()
            throw (error as? GeminiBridgeError) == .timedOut ? GeminiBridgeError.setupTimedOut : error
        }
        guard gen == generation, isConnectingPhase else {
            await connection.close()
            throw GeminiBridgeError.cancelled
        }

        self.connection = connection
        let previousCursor = cursor
        var resendFrom = audio.oldestStart
        if isReconnect {
            resendFrom = max(Int64(ledger.resendStart() * Double(PCMChunker.sampleRate)), audio.oldestStart)
            if audio.oldestStart > previousCursor {
                report(.audioDropped(seconds: Double(audio.oldestStart - previousCursor) / Double(PCMChunker.sampleRate)))
            }
        }
        cursor = audio.alignedStart(atOrBefore: resendFrom)
        ledger.connectionResumed(streamBase: seconds(cursor),
                                 resentEnd: seconds(isReconnect ? max(previousCursor, cursor) : cursor),
                                 now: now())
        phase = .live
        goAwayPending = false
        receiveTask = Task { await self.receiveLoop(connection, generation: gen) }
        report(isReconnect ? .resumed(direction: direction, sessionKept: usedHandle != nil) : .live(direction: direction))
        pump(generation: gen)
    }

    private static func awaitSetupComplete(_ connection: any LiveConnection) async throws {
        while true {
            let frame = try await connection.receive()
            if let message = LiveWire.decode(frame), message.setupComplete != nil { return }
        }
    }

    private func receiveLoop(_ connection: any LiveConnection, generation gen: Int) async {
        while !Task.isCancelled {
            let frame: LiveFrame
            do {
                frame = try await connection.receive()
            } catch {
                await connectionFailed(generation: gen, error: error)
                return
            }
            guard gen == generation else { return }
            handle(frame, generation: gen)
        }
    }

    private func handle(_ frame: LiveFrame, generation gen: Int) {
        guard let message = LiveWire.decode(frame) else { return }
        let time = now()
        if let update = message.sessionResumptionUpdate, update.resumable == true,
           let handle = update.newHandle, !handle.isEmpty {
            resumptionHandle = handle
        }
        if let activity = message.voiceActivity, let type = activity.type,
           type == "ACTIVITY_START" || type == "ACTIVITY_END" {
            ledger.sentPosition = seconds(cursor)
            ledger.activity(start: type == "ACTIVITY_START", offset: LiveWire.seconds(activity.audioOffset), now: time)
        }
        if let content = message.serverContent {
            ledger.sentPosition = seconds(cursor)
            var updates: [LiveUpdate] = []
            if let interim = content.interimInputTranscription, let text = interim.text {
                updates += ledger.input(text: text, isFinal: false, languageCode: interim.languageCode,
                                        startOffset: LiveWire.seconds(interim.startOffset),
                                        endOffset: LiveWire.seconds(interim.endOffset), now: time)
            }
            if let input = content.inputTranscription, let text = input.text {
                updates += ledger.input(text: text, isFinal: true, languageCode: input.languageCode,
                                        startOffset: LiveWire.seconds(input.startOffset),
                                        endOffset: LiveWire.seconds(input.endOffset), now: time)
            }
            if let output = content.outputTranscription, let text = output.text {
                updates += ledger.output(text: text, now: time)
            }
            if content.interrupted == true { ledger.interrupted(now: time) }
            if content.turnComplete == true { ledger.turnComplete(now: time) }
            deliver(updates)
            scheduleTick()
            if goAwayPending, !ledger.hasActiveResponse {
                restartConnection(generation: gen, planned: true)
                return
            }
        }
        if let goAway = message.goAway {
            handleGoAway(timeLeft: LiveWire.seconds(goAway.timeLeft), generation: gen)
        }
    }

    private func handleGoAway(timeLeft: Double?, generation gen: Int) {
        guard gen == generation, phase == .live, !goAwayPending else { return }
        goAwayPending = true
        report(.handover)
        if !ledger.hasActiveResponse {
            restartConnection(generation: gen, planned: true)
            return
        }
        let wait = max(0, (timeLeft ?? 5) - configuration.goAwayMargin)
        handoverTask = Task {
            try? await Task.sleep(for: .seconds(wait))
            self.forceHandover(generation: gen)
        }
    }

    private func forceHandover(generation gen: Int) {
        guard gen == generation, phase == .live, goAwayPending else { return }
        restartConnection(generation: gen, planned: true)
    }

    private func connectionFailed(generation gen: Int, error: any Error) async {
        guard gen == generation, phase == .live else { return }
        let mapped = (error as? GeminiBridgeError) ?? .connectionFailed(Redactor.describe(error))
        dropConnection()
        deliver(ledger.connectionLost(now: now()))
        scheduleTick()
        if let sentAt = contextUpdateSentAt, now() - sentAt < 5, Self.isRejection(mapped) {
            // The server refused the mid-session contextUpdate: carry the new direction in a fresh setup.
            contextUpdateRejected = true
            contextUpdateSentAt = nil
            beginReconnect(reason: mapped, planned: true)
        } else if mapped.isRetryable {
            beginReconnect(reason: mapped, planned: false)
        } else {
            fail(mapped)
        }
    }

    private static func isRejection(_ error: GeminiBridgeError) -> Bool {
        switch error {
        case .invalidRequest: return true
        case .closed(let code, _): return code == 1007 || code == 1003
        default: return false
        }
    }

    /// Planned reconnect (goAway handover or direction change with `.reconnect`).
    private func restartConnection(generation gen: Int, planned: Bool) {
        guard gen == generation, phase == .live else { return }
        goAwayPending = false
        dropConnection()
        deliver(ledger.connectionLost(now: now()))
        scheduleTick()
        beginReconnect(reason: nil, planned: planned)
    }

    private func dropConnection() {
        generation += 1
        receiveTask?.cancel()
        receiveTask = nil
        handoverTask?.cancel()
        handoverTask = nil
        pumpGeneration = nil
        if let old = connection {
            connection = nil
            Task { await old.close() }
        }
    }

    private func beginReconnect(reason: GeminiBridgeError?, planned: Bool) {
        phase = .reconnecting
        let gen = generation
        reconnectTask?.cancel()
        reconnectTask = Task { await self.reconnectLoop(generation: gen, reason: reason, planned: planned) }
    }

    private func reconnectLoop(generation gen: Int, reason: GeminiBridgeError?, planned: Bool) async {
        let maxAttempts = max(1, configuration.maxReconnectAttempts)
        var lastReason = reason
        for attempt in 1...maxAttempts {
            guard gen == generation, phase == .reconnecting else { return }
            if !(planned && attempt == 1) {
                report(.reconnecting(attempt: attempt, maxAttempts: maxAttempts,
                                     reason: lastReason.map(describe) ?? "서버 세션 교체"))
                let delay = min(configuration.reconnectMaxDelay,
                                configuration.reconnectBaseDelay * pow(2, Double(attempt - 1)))
                try? await Task.sleep(for: .seconds(delay))
                guard gen == generation, phase == .reconnecting else { return }
            }
            do {
                try await connect(generation: gen, isReconnect: true)
                return
            } catch {
                guard gen == generation, phase == .reconnecting else { return }
                let mapped = (error as? GeminiBridgeError) ?? .connectionFailed(Redactor.describe(error))
                lastReason = mapped
                if !mapped.isRetryable {
                    // A stale resumption handle is rejected as an invalid request: retry with a fresh session.
                    if case .invalidRequest = mapped, resumptionHandle != nil {
                        resumptionHandle = nil
                        continue
                    }
                    fail(mapped)
                    return
                }
                if attempt >= 2 { resumptionHandle = nil }
            }
        }
        fail(.reconnectExhausted)
    }

    private func fail(_ error: GeminiBridgeError) {
        deliver(ledger.finalizeAll(now: now()))
        report(.failed(reason: describe(error)))
        teardown()
        phase = .failed
    }

    private func teardown() {
        session += 1
        generation += 1
        receiveTask?.cancel()
        tickTask?.cancel()
        reconnectTask?.cancel()
        handoverTask?.cancel()
        receiveTask = nil
        tickTask = nil
        reconnectTask = nil
        handoverTask = nil
        pumpGeneration = nil
        if let old = connection {
            connection = nil
            Task { await old.close() }
        }
        resetBuffers()
        onUpdate = nil
        onStatusChange = nil
    }

    private func resetBuffers() {
        chunker.reset()
        audio.reset()
        cursor = 0
        resumptionHandle = nil
        goAwayPending = false
        contextUpdateSentAt = nil
        contextUpdateRejected = false
    }

    // MARK: Audio pump

    private func pump(generation gen: Int) {
        guard pumpGeneration != gen, gen == generation, phase == .live || phase == .stopping,
              let connection else { return }
        pumpGeneration = gen
        Task { await self.pumpLoop(connection, generation: gen) }
    }

    private func pumpLoop(_ connection: any LiveConnection, generation gen: Int) async {
        defer { if pumpGeneration == gen { pumpGeneration = nil } }
        while gen == generation, self.connection != nil {
            guard let chunk = audio.next(after: cursor) else { return }
            if chunk.start > cursor {
                report(.audioDropped(seconds: Double(chunk.start - cursor) / Double(PCMChunker.sampleRate)))
            }
            cursor = chunk.end
            ledger.sentPosition = seconds(cursor)
            do {
                try await connection.send(LiveWire.audio(chunk.data))
            } catch {
                await connectionFailed(generation: gen, error: error)
                return
            }
        }
    }

    // MARK: Timers and delivery

    private func scheduleTick() {
        tickTask?.cancel()
        guard let deadline = ledger.nextDeadline() else {
            tickTask = nil
            return
        }
        let delay = max(0.001, deadline - now())
        let current = session
        tickTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self.tick(session: current)
        }
    }

    private func tick(session current: Int) {
        guard current == session, phase != .idle, phase != .failed else { return }
        deliver(ledger.tick(now: now()))
        scheduleTick()
    }

    private func deliver(_ updates: [LiveUpdate]) {
        guard let onUpdate else { return }
        for update in updates { onUpdate(update) }
    }

    private func report(_ status: LiveStatus) {
        onStatusChange?(status)
    }

    private func describe(_ error: GeminiBridgeError) -> String {
        Redactor.shortReason(error.errorDescription ?? "오류", key: key)
    }

    private func now() -> TimeInterval {
        let elapsed = origin.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    private func seconds(_ samples: Int64) -> Double {
        Double(samples) / Double(PCMChunker.sampleRate)
    }
}

/// Bounded log of 100 ms PCM chunks keyed by stream position (samples since start).
struct AudioLog {
    struct Chunk {
        let start: Int64
        let data: Data
        var end: Int64 { start + Int64(data.count / 2) }
    }

    let capacitySamples: Int64
    private(set) var chunks: [Chunk] = []
    private(set) var end: Int64 = 0

    init(capacitySamples: Int64) {
        self.capacitySamples = capacitySamples
    }

    var oldestStart: Int64 { chunks.first?.start ?? end }

    mutating func append(_ data: Data) {
        let chunk = Chunk(start: end, data: data)
        chunks.append(chunk)
        end = chunk.end
        while let first = chunks.first, end - first.start > capacitySamples, chunks.count > 1 {
            chunks.removeFirst()
        }
    }

    func next(after position: Int64) -> Chunk? {
        chunks.first { $0.end > position }
    }

    /// Start of the chunk containing `position` (chunks are re-sent whole).
    func alignedStart(atOrBefore position: Int64) -> Int64 {
        if let chunk = chunks.last(where: { $0.start <= position }) { return chunk.start }
        return oldestStart
    }

    mutating func reset() {
        chunks.removeAll()
        end = 0
    }
}

/// Races `operation` against a timer without waiting for the loser, so an operation that ignores
/// cancellation (a blocked socket read) cannot stall the caller. Throws `GeminiBridgeError.timedOut`.
func withTimeout<T: Sendable>(_ seconds: TimeInterval,
                              _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    let race = Race<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            race.install(continuation)
            let work = Task {
                do { race.finish(.success(try await operation())) } catch { race.finish(.failure(error)) }
            }
            let timer = Task {
                try? await Task.sleep(for: .seconds(max(0, seconds)))
                race.finish(.failure(GeminiBridgeError.timedOut))
            }
            race.attach(work: work, timer: timer)
        }
    } onCancel: {
        race.finish(.failure(GeminiBridgeError.cancelled))
    }
}

private final class Race<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, any Error>?
    private var pending: Result<T, any Error>?
    private var done = false
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    func install(_ continuation: CheckedContinuation<T, any Error>) {
        let early: Result<T, any Error>? = lock.withLock {
            if done, let pending { self.pending = nil; return pending }
            self.continuation = continuation
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func attach(work: Task<Void, Never>, timer: Task<Void, Never>) {
        let finished = lock.withLock { () -> Bool in
            self.work = work
            self.timer = timer
            return done
        }
        if finished {
            work.cancel()
            timer.cancel()
        }
    }

    func finish(_ result: Result<T, any Error>) {
        let (continuation, work, timer): (CheckedContinuation<T, any Error>?, Task<Void, Never>?, Task<Void, Never>?) = lock.withLock {
            guard !done else { return (nil, nil, nil) }
            done = true
            let continuation = self.continuation
            self.continuation = nil
            if continuation == nil { pending = result }
            return (continuation, self.work, self.timer)
        }
        continuation?.resume(with: result)
        work?.cancel()
        timer?.cancel()
    }
}
