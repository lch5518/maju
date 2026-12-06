import Foundation
@testable import GeminiBridge

/// Dummy credential used by every test. It is not a real key.
let dummyKey = "TEST-ONLY-KEY-0123456789abcdef"

/// Polls until `condition` holds or the timeout passes.
@discardableResult
func eventually(timeout: Duration = .seconds(3), _ condition: @Sendable () async -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

func json(_ text: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
}

func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

extension Dictionary where Key == String, Value == Any {
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    func string(_ key: String) -> String? { self[key] as? String }
}

/// Collects callbacks from the interpreter.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _updates: [LiveUpdate] = []
    private var _statuses: [LiveStatus] = []
    private var _texts: [String] = []

    var updates: [LiveUpdate] { lock.withLock { _updates } }
    var statuses: [LiveStatus] { lock.withLock { _statuses } }
    var statusTexts: [String] { lock.withLock { _texts } }

    var onUpdate: @Sendable (LiveUpdate) -> Void {
        { [self] update in lock.withLock { _updates.append(update) } }
    }

    var onStatus: @Sendable (LiveStatus) -> Void {
        { [self] status in lock.withLock { _statuses.append(status); _texts.append(status.description) } }
    }

    var onStatusText: @Sendable (String) -> Void {
        { [self] text in lock.withLock { _texts.append(text) } }
    }

    /// Latest version of every row, in first-seen order.
    var rows: [LiveUpdate] {
        let all = updates
        var order: [UUID] = []
        var latest: [UUID: LiveUpdate] = [:]
        for update in all {
            if latest[update.id] == nil { order.append(update.id) }
            latest[update.id] = update
        }
        return order.compactMap { latest[$0] }
    }

    func hasStatus(_ predicate: (LiveStatus) -> Bool) -> Bool { statuses.contains(where: predicate) }
}

// MARK: Stateful mock Live server (in-process transport)

/// Async FIFO of frames delivered to the client; finishing delivers remaining frames, then the error.
final class FrameQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [LiveFrame] = []
    private var waiter: CheckedContinuation<LiveFrame, any Error>?
    private var terminal: (any Error)?

    func push(_ frame: LiveFrame) {
        let waiter: CheckedContinuation<LiveFrame, any Error>? = lock.withLock {
            guard terminal == nil else { return nil }
            if let waiter = self.waiter { self.waiter = nil; return waiter }
            buffer.append(frame)
            return nil
        }
        waiter?.resume(returning: frame)
    }

    func finish(_ error: any Error) {
        let waiter: CheckedContinuation<LiveFrame, any Error>? = lock.withLock {
            guard terminal == nil else { return nil }
            terminal = error
            defer { self.waiter = nil }
            return buffer.isEmpty ? self.waiter : nil
        }
        waiter?.resume(throwing: error)
    }

    func next() async throws -> LiveFrame {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<LiveFrame, any Error>) in
                enum Step { case frame(LiveFrame), error(any Error), wait }
                let step: Step = lock.withLock {
                    if !buffer.isEmpty { return .frame(buffer.removeFirst()) }
                    if let terminal { return .error(terminal) }
                    waiter = continuation
                    return .wait
                }
                switch step {
                case .frame(let frame): continuation.resume(returning: frame)
                case .error(let error): continuation.resume(throwing: error)
                case .wait: break
                }
            }
        } onCancel: {
            let waiter: CheckedContinuation<LiveFrame, any Error>? = lock.withLock {
                defer { self.waiter = nil }
                return self.waiter
            }
            waiter?.resume(throwing: CancellationError())
        }
    }
}

final class MockConnection: LiveConnection, @unchecked Sendable {
    let request: URLRequest
    let index: Int
    private let lock = NSLock()
    private let queue = FrameQueue()
    private var _sent: [String] = []
    private var _closedByClient = false
    private var dead = false
    private var _stallSends = false
    private var stalled: [CheckedContinuation<Void, any Error>] = []
    var autoSetupComplete: Bool
    var resumptionHandle: String?

    init(request: URLRequest, index: Int, autoSetupComplete: Bool, resumptionHandle: String?) {
        self.request = request
        self.index = index
        self.autoSetupComplete = autoSetupComplete
        self.resumptionHandle = resumptionHandle
    }

    var sent: [String] { lock.withLock { _sent } }
    var closedByClient: Bool { lock.withLock { _closedByClient } }
    var setup: [String: Any]? { sent.first.map(json)?.dict("setup") }

    /// Decoded audio chunks (Int16 samples per frame), in send order.
    var audioFrames: [[Int16]] {
        sent.compactMap { text -> [Int16]? in
            guard let audio = json(text).dict("realtimeInput")?.dict("audio"),
                  let b64 = audio.string("data"), let data = Data(base64Encoded: b64) else { return nil }
            return stride(from: 0, to: data.count - 1, by: 2).map {
                Int16(bitPattern: UInt16(data[$0]) | (UInt16(data[$0 + 1]) << 8))
            }
        }
    }

    var contextUpdates: [[String: Any]] { sent.compactMap { json($0).dict("contextUpdate") } }

    /// When set, every later send blocks until the client closes the connection (a stalled socket).
    func stallSends() { lock.withLock { _stallSends = true } }

    func send(_ text: String) async throws {
        if lock.withLock({ _stallSends }) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let isDead: Bool = lock.withLock {
                    if dead { return true }
                    stalled.append(continuation)
                    return false
                }
                if isDead { continuation.resume(throwing: GeminiBridgeError.closed(code: 1006, reason: nil)) }
            }
        }
        let isSetup: Bool = try lock.withLock {
            if dead { throw GeminiBridgeError.closed(code: 1006, reason: nil) }
            _sent.append(text)
            return _sent.count == 1 && text.contains("\"setup\"")
        }
        if isSetup && autoSetupComplete {
            queue.push(.text("{\"setupComplete\":{}}"))
            if let handle = resumptionHandle {
                serverSends("{\"sessionResumptionUpdate\":{\"newHandle\":\"\(handle)\",\"resumable\":true}}")
            }
        }
    }

    func receive() async throws -> LiveFrame { try await queue.next() }

    func close() async {
        let waiting: [CheckedContinuation<Void, any Error>] = lock.withLock {
            _closedByClient = true
            dead = true
            defer { stalled = [] }
            return stalled
        }
        waiting.forEach { $0.resume(throwing: GeminiBridgeError.closed(code: 1000, reason: nil)) }
        queue.finish(GeminiBridgeError.closed(code: 1000, reason: nil))
    }

    // Server-side controls
    func serverSends(_ text: String) { queue.push(.text(text)) }
    func serverSendsBinary(_ text: String) { queue.push(.binary(Data(text.utf8))) }
    func completeSetup() { queue.push(.text("{\"setupComplete\":{}}")) }
    func serverCloses(code: Int, reason: String?) {
        lock.withLock { dead = true }
        queue.finish(GeminiBridgeError.fromClose(code: code, reason: reason, key: nil))
    }
}

final class MockLiveServer: LiveTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _connections: [MockConnection] = []
    private var _connectErrors: [GeminiBridgeError] = []
    private var _requests: [URLRequest] = []
    private var paused = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []
    var autoSetupComplete = true
    /// Handles issued after setup on each connection ("h-1", "h-2", …) when enabled.
    var issueHandles = true

    var connections: [MockConnection] { lock.withLock { _connections } }
    var requests: [URLRequest] { lock.withLock { _requests } }
    var connectAttempts: Int { requests.count }

    func failNextConnects(_ errors: [GeminiBridgeError]) { lock.withLock { _connectErrors += errors } }

    func pauseConnects() { lock.withLock { paused = true } }

    func resumeConnects() {
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            paused = false
            defer { gateWaiters = [] }
            return gateWaiters
        }
        waiters.forEach { $0.resume() }
    }

    func connect(_ request: URLRequest) async throws -> any LiveConnection {
        lock.withLock { _requests.append(request) }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let wait: Bool = lock.withLock {
                if paused { gateWaiters.append(continuation); return true }
                return false
            }
            if !wait { continuation.resume() }
        }
        let outcome: Result<MockConnection, GeminiBridgeError> = lock.withLock {
            if !_connectErrors.isEmpty { return .failure(_connectErrors.removeFirst()) }
            let index = _connections.count
            let connection = MockConnection(request: request, index: index, autoSetupComplete: autoSetupComplete,
                                            resumptionHandle: issueHandles ? "h-\(index + 1)" : nil)
            _connections.append(connection)
            return .success(connection)
        }
        return try outcome.get()
    }

    func connection(_ index: Int) async -> MockConnection? {
        await eventually { self.connections.count > index }
        return connections.count > index ? connections[index] : nil
    }

    /// The `index`th connection after the client has sent its `setup` frame. A connection is registered
    /// here as soon as `connect` returns, and the interpreter sends `setup` afterwards on its own task, so
    /// reading `setup` right after `connection(_:)` races. Nil if no setup arrives within the timeout.
    func connectionAfterSetup(_ index: Int) async -> MockConnection? {
        guard let connection = await connection(index) else { return nil }
        await eventually { connection.setup != nil }
        return connection.setup != nil ? connection : nil
    }
}

/// Configuration with short timings for tests.
func fastConfiguration() -> LiveConfiguration {
    var configuration = LiveConfiguration()
    configuration.finalizeDelay = 0.05
    configuration.lateInputWindow = 0.3
    configuration.reconnectBaseDelay = 0.01
    configuration.reconnectMaxDelay = 0.05
    configuration.maxReconnectAttempts = 3
    configuration.stopGrace = 0.3
    configuration.connectTimeout = 2
    configuration.setupTimeout = 1
    return configuration
}

/// `count` 100 ms chunks whose samples all equal `chunkValue(k)` so frames can be identified on the wire.
func taggedChunk(_ k: Int) -> [Float] { Array(repeating: Float(k) / 1000, count: 1600) }

func chunkTag(_ samples: [Int16]) -> Int { Int((Double(samples.first ?? 0) / 32767 * 1000).rounded()) }

func serverInput(_ text: String) -> String { "{\"serverContent\":{\"inputTranscription\":{\"text\":\(quote(text))}}}" }
func serverInterim(_ text: String) -> String { "{\"serverContent\":{\"interimInputTranscription\":{\"text\":\(quote(text))}}}" }
func serverOutput(_ text: String) -> String { "{\"serverContent\":{\"outputTranscription\":{\"text\":\(quote(text))}}}" }
let serverTurnComplete = "{\"serverContent\":{\"turnComplete\":true}}"

func quote(_ text: String) -> String {
    let data = try! JSONSerialization.data(withJSONObject: [text])
    let array = String(decoding: data, as: UTF8.self)
    return String(array.dropFirst().dropLast())
}
