import Foundation
import Network
import Testing
@testable import GeminiBridge

/// Resumes a continuation at most once (Network state handlers fire repeatedly).
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}

private func startListener(_ listener: NWListener, queue: DispatchQueue) async throws -> UInt16 {
    let once = Once()
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: once.run { continuation.resume() }
            case .failed(let error): once.run { continuation.resume(throwing: error) }
            default: break
            }
        }
        listener.start(queue: queue)
    }
    return listener.port?.rawValue ?? 0
}

private func loopbackParameters(_ base: NWParameters) -> NWParameters {
    base.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
    base.allowLocalEndpointReuse = true
    return base
}

/// Minimal WebSocket server on 127.0.0.1 used to exercise the real `URLSessionLiveTransport`.
final class LoopbackWebSocketServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "geminibridge.tests.ws")
    private let lock = NSLock()
    private var listener: NWListener?
    private var _connections: [NWConnection] = []
    private var _received: [String] = []
    private var _headers: [[String: String]] = []
    var onText: (@Sendable (String, NWConnection) -> Void)?

    var received: [String] { lock.withLock { _received } }
    var headers: [[String: String]] { lock.withLock { _headers } }
    var connectionCount: Int { lock.withLock { _connections.count } }

    func start() async throws -> UInt16 {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.setClientRequestHandler(queue) { [weak self] _, additionalHeaders in
            var map: [String: String] = [:]
            for header in additionalHeaders { map[header.name.lowercased()] = header.value }
            self?.lock.withLock { self?._headers.append(map) }
            return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        let parameters = loopbackParameters(NWParameters.tcp)
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        return try await startListener(listener, queue: queue)
    }

    func stop() {
        listener?.cancel()
        lock.withLock { _connections }.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        lock.withLock { _connections.append(connection) }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, error == nil else { return }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if metadata?.opcode == .close { return }
            if metadata?.opcode == .text, let data {
                let text = String(decoding: data, as: UTF8.self)
                self.lock.withLock { self._received.append(text) }
                self.onText?(text, connection)
            }
            self.receive(on: connection)
        }
    }

    func send(_ text: String, on connection: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
        connection.send(content: Data(text.utf8), contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    func closeLatest(code: NWProtocolWebSocket.CloseCode, reason: String) {
        guard let connection = lock.withLock({ _connections.last }) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
        metadata.closeCode = code
        let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
        connection.send(content: Data(reason.utf8), contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }
}

/// Minimal HTTP/1.1 server on 127.0.0.1 that records one request per connection and replies with JSON.
final class LoopbackHTTPServer: @unchecked Sendable {
    struct Request {
        let line: String
        let headers: [String: String]
        let body: Data
    }

    private let queue = DispatchQueue(label: "geminibridge.tests.http")
    private let lock = NSLock()
    private var listener: NWListener?
    private var _requests: [Request] = []
    let responseStatus: Int
    let responseBody: String

    init(status: Int, body: String) {
        responseStatus = status
        responseBody = body
    }

    var requests: [Request] { lock.withLock { _requests } }

    func start() async throws -> UInt16 {
        let listener = try NWListener(using: loopbackParameters(NWParameters.tcp))
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: self?.queue ?? .global())
            self?.read(connection, buffer: Data())
        }
        self.listener = listener
        return try await startListener(listener, queue: queue)
    }

    func stop() { listener?.cancel() }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                self.lock.withLock { self._requests.append(request) }
                let body = Data(self.responseBody.utf8)
                let head = "HTTP/1.1 \(self.responseStatus) X\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if error == nil, !isComplete {
                self.read(connection, buffer: buffer)
            } else {
                connection.cancel()
            }
        }
    }

    private static func parse(_ data: Data) -> Request? {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<separator.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let line = lines.removeFirst()
        var headers: [String: String] = [:]
        for header in lines {
            guard let colon = header.firstIndex(of: ":") else { continue }
            headers[header[..<colon].lowercased()] = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[separator.upperBound...]
        guard body.count >= length else { return nil }
        return Request(line: line, headers: headers, body: Data(body.prefix(length)))
    }
}

/// Tests that touch the process-wide endpoint override run one at a time.
@Suite(.serialized) struct LoopbackTests {
    @Test func overrideAcceptsOnlyLoopbackAndRestoresDefaults() {
        defer { GeminiEndpoint.override(live: nil, rest: nil) }
        GeminiEndpoint.override(live: URL(string: "wss://example.com/ws"), rest: URL(string: "https://example.com/v1beta/decisions"))
        #expect(GeminiEndpoint.live == GeminiEndpoint.defaultLive)
        #expect(GeminiEndpoint.rest == GeminiEndpoint.defaultREST)
        GeminiEndpoint.override(live: URL(string: "ws://127.0.0.1:9/ws/x"), rest: URL(string: "http://localhost:9/v1beta/decisions"))
        #expect(GeminiEndpoint.live.absoluteString == "ws://127.0.0.1:9/ws/x")
        #expect(GeminiEndpoint.rest.absoluteString == "http://localhost:9/v1beta/decisions")
        GeminiEndpoint.override(live: nil, rest: nil)
        #expect(GeminiEndpoint.live == GeminiEndpoint.defaultLive)
        #expect(GeminiEndpoint.rest == GeminiEndpoint.defaultREST)
    }

    @Test func realWebSocketTransportAgainstLoopbackServer() async throws {
        let server = LoopbackWebSocketServer()
        server.onText = { [server] text, connection in
            let message = json(text)
            if message["setup"] != nil {
                server.send("{\"setupComplete\":{}}", on: connection)
                server.send("{\"sessionResumptionUpdate\":{\"newHandle\":\"loop-1\",\"resumable\":true}}", on: connection)
            } else if message.dict("realtimeInput")?["audio"] != nil, server.received.filter({ $0.contains("\"audio\"") }).count == 3 {
                server.send(serverInterim("How many"), on: connection)
                server.send("{\"serverContent\":{\"modelTurn\":{\"parts\":[{\"inlineData\":{\"mimeType\":\"audio/pcm;rate=24000\",\"data\":\"\(Data(count: 9600).base64EncodedString())\"}}]},\"outputTranscription\":{\"text\":\"몇 명\"}}}", on: connection)
                server.send(serverInput("How many people?"), on: connection)
                server.send(serverOutput("이에요?"), on: connection)
                server.send(serverTurnComplete, on: connection)
            }
        }
        let port = try await server.start()
        defer {
            GeminiEndpoint.override(live: nil, rest: nil)
            server.stop()
        }
        GeminiEndpoint.override(live: URL(string: "ws://127.0.0.1:\(port)/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"), rest: nil)

        let interpreter = LiveInterpreter(configuration: fastConfiguration())
        let recorder = Recorder()
        try await interpreter.start(key: dummyKey, language: "en", onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
        #expect(server.headers.first?["x-goog-api-key"] == dummyKey)
        let setup = try #require(server.received.first.map(json)?.dict("setup"))
        #expect(setup.string("model") == "models/gemini-4-live")

        for k in 1...3 { await interpreter.push(taggedChunk(k)) }
        #expect(await eventually { recorder.rows.first?.isFinal == true })
        let row = try #require(recorder.rows.first)
        #expect(row.source == "How many people?")
        #expect(row.translation == "몇 명이에요?")
        #expect(row.language == "en")
        let audio = server.received.compactMap { json($0).dict("realtimeInput")?.dict("audio") }
        #expect(audio.count == 3)
        #expect(audio.allSatisfy { $0.string("mimeType") == "audio/pcm;rate=16000" && Data(base64Encoded: $0.string("data") ?? "")?.count == 3200 })

        // A policy-violation close with an auth reason is fatal: visible status, no reconnect loop.
        server.closeLatest(code: .protocolCode(.policyViolation), reason: "API key not valid. Please pass a valid API key.")
        #expect(await eventually { recorder.statuses.last == .failed(reason: "API 키가 거부되었습니다.") })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(server.connectionCount == 1)
        #expect(recorder.statusTexts.allSatisfy { !$0.contains(dummyKey) })
        await interpreter.stop()
    }

    @Test func realWebSocketTransportReconnectsAfterServerDrop() async throws {
        let server = LoopbackWebSocketServer()
        server.onText = { [server] text, connection in
            if json(text)["setup"] != nil {
                server.send("{\"setupComplete\":{}}", on: connection)
                server.send("{\"sessionResumptionUpdate\":{\"newHandle\":\"loop-\(server.connectionCount)\",\"resumable\":true}}", on: connection)
            }
        }
        let port = try await server.start()
        defer {
            GeminiEndpoint.override(live: nil, rest: nil)
            server.stop()
        }
        GeminiEndpoint.override(live: URL(string: "ws://127.0.0.1:\(port)/ws/live"), rest: nil)
        let interpreter = LiveInterpreter(configuration: fastConfiguration())
        let recorder = Recorder()
        try await interpreter.start(key: dummyKey, language: nil, onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
        #expect(await eventually { server.received.count >= 1 })
        #expect(await eventually { await interpreter.hasResumptionHandle })
        server.closeLatest(code: .protocolCode(.internalServerError), reason: "Internal error encountered.")
        #expect(await eventually { server.connectionCount == 2 && server.received.filter { $0.contains("\"setup\"") }.count == 2 })
        let secondSetup = try #require(server.received.filter { $0.contains("\"setup\"") }.last.map(json)?.dict("setup"))
        #expect(secondSetup.dict("sessionResumption")?.string("handle") == "loop-1")
        #expect(await eventually { recorder.hasStatus { $0 == .resumed(direction: nil, sessionKept: true) } })
        await interpreter.stop()
    }

    @Test func failedHandshakeIsTypedAndReleasesTheSession() async throws {
        let server = LoopbackHTTPServer(status: 403, body: #"{"error":{"code":403,"status":"PERMISSION_DENIED"}}"#)
        let port = try await server.start()
        defer {
            GeminiEndpoint.override(live: nil, rest: nil)
            server.stop()
        }
        GeminiEndpoint.override(live: URL(string: "ws://127.0.0.1:\(port)/ws/live"), rest: nil)
        let interpreter = LiveInterpreter(configuration: fastConfiguration())
        let recorder = Recorder()
        await #expect(throws: GeminiBridgeError.authenticationFailed) {
            try await interpreter.start(key: dummyKey, language: nil, onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
        }
        #expect(server.requests.first?.headers["x-goog-api-key"] == dummyKey)
        #expect(server.requests.first?.line.contains(dummyKey) == false)
        // Every URLSession-backed connection created so far in this serialized suite has been released.
        #expect(await eventually { URLSessionLiveConnection.liveInstances.withLock { $0 } == 0 })
        // Refused TCP connection: typed, retried once, and also released.
        GeminiEndpoint.override(live: URL(string: "ws://127.0.0.1:1/ws/live"), rest: nil)
        await #expect(throws: GeminiBridgeError.self) {
            try await interpreter.start(key: dummyKey, language: nil, onUpdate: { _ in }, onStatus: { _ in })
        }
        #expect(await eventually { URLSessionLiveConnection.liveInstances.withLock { $0 } == 0 })
    }

    @Test func realDecisionsRequestAgainstLoopbackServer() async throws {
        let server = LoopbackHTTPServer(status: 200, body: #"{"answers":{"word":{"type":"choice","choice":"use_01","confidence":0.97,"probabilities":{"keep_original":0.03,"use_01":0.97}}},"usage":{"total_input_tokens":80,"total_output_tokens":0,"total_tokens":80}}"#)
        let port = try await server.start()
        defer {
            GeminiEndpoint.override(live: nil, rest: nil)
            server.stop()
        }
        GeminiEndpoint.override(live: nil, rest: URL(string: "http://127.0.0.1:\(port)/v1beta/decisions"))
        let result = try await WordDecision.choose(key: dummyKey, context: "we use Cooper Netties for orchestration",
                                                   original: "Cooper Netties", replacements: ["Kubernetes"])
        #expect(result == "Kubernetes")
        let request = try #require(server.requests.first)
        #expect(request.line == "POST /v1beta/decisions HTTP/1.1")
        #expect(request.headers["x-goog-api-key"] == dummyKey)
        #expect(request.headers["content-type"] == "application/json")
        let body = json(request.body)
        #expect(body.string("model") == "gemini-decision-1")
        #expect(body.dict("questions")?.dict("word")?.string("type") == "choice")
    }

    @Test func realDecisionsErrorAgainstLoopbackServer() async throws {
        let server = LoopbackHTTPServer(status: 400, body: #"{"error":{"code":"safety","message":"blocked words"}}"#)
        let port = try await server.start()
        defer {
            GeminiEndpoint.override(live: nil, rest: nil)
            server.stop()
        }
        GeminiEndpoint.override(live: nil, rest: URL(string: "http://127.0.0.1:\(port)/v1beta/decisions"))
        await #expect(throws: GeminiBridgeError.invalidRequest(code: "safety")) {
            try await WordDecision.choose(key: dummyKey, context: "a b", original: "a", replacements: ["c"])
        }
    }
}
