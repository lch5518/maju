import Foundation
import Network
import Synchronization

// 실제 GeminiBridge(URLSessionWebSocketTask / URLSession)가 접속하는 127.0.0.1 모의 서버.
// GeminiEndpoint.override(live:rest:) 로 공식 엔드포인트 대신 여기로 향하게 하고,
// 네트워크 경계(소켓)에서 직렬화된 프레임과 요청을 그대로 셉니다.

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in defer { done = true }; return !done }
        if first { body() }
    }
}

private func startListener(_ listener: NWListener, queue: DispatchQueue) async throws -> UInt16 {
    let once = Once()
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: once.run { c.resume() }
            case .failed(let e): once.run { c.resume(throwing: e) }
            default: break
            }
        }
        listener.start(queue: queue)
    }
    return listener.port?.rawValue ?? 0
}

private func loopback(_ p: NWParameters) -> NWParameters {
    p.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
    p.allowLocalEndpointReuse = true
    return p
}

/// 서버가 받은 Live 프레임 하나.
struct LiveFrameRecord: Sendable {
    enum Kind: String, Sendable { case setup, audio, audioStreamEnd, contextUpdate, other }
    let kind: Kind
    let text: String
    /// audio 프레임 첫 샘플에 실린 일련번호 (테스트가 넣은 태그).
    let tag: Int?
}

/// 발화 대본: 몇 번째 오디오 프레임에서 어떤 전사/번역을 보낼지.
struct LiveScriptLine: Sendable {
    let afterAudioFrames: Int
    let source: String
    let language: String
    let translation: String
}

/// 임의의 서버 메시지: n 번째 오디오 프레임을 받으면 그대로 보냄 (진행형 입력 전사, 늦은·반복 번역 재현).
struct LiveTimelineEvent: Sendable {
    let afterAudioFrames: Int
    let messages: [String]

    static func input(_ text: String, at frame: Int, offset: Double? = nil) -> LiveTimelineEvent {
        var t: [String: Any] = ["text": text]
        if let offset { t["startOffset"] = "\(offset)s"; t["endOffset"] = "\(offset + 2.5)s" }
        return LiveTimelineEvent(afterAudioFrames: frame, messages: [MockLiveServer.json(["serverContent": ["inputTranscription": t]])])
    }

    static func output(_ text: String, at frame: Int, complete: Bool = false) -> LiveTimelineEvent {
        var messages = [MockLiveServer.json(["serverContent": ["outputTranscription": ["text": text]]])]
        if complete { messages.append(MockLiveServer.json(["serverContent": ["turnComplete": true]])) }
        return LiveTimelineEvent(afterAudioFrames: frame, messages: messages)
    }
}

final class MockLiveServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "maru.tests.live")
    private let state = Mutex<(frames: [LiveFrameRecord], connections: Int, headers: [[String: String]], paths: [String], audio: Int, sentLines: Int)>(([], 0, [], [], 0, 0))
    private var listener: NWListener?
    private var conns: [NWConnection] = []
    let script: [LiveScriptLine]
    let timeline: [LiveTimelineEvent]

    init(script: [LiveScriptLine], timeline: [LiveTimelineEvent] = []) {
        self.script = script
        self.timeline = timeline
    }

    var frames: [LiveFrameRecord] { state.withLock { $0.frames } }
    var connections: Int { state.withLock { $0.connections } }
    var headers: [[String: String]] { state.withLock { $0.headers } }
    func count(_ kind: LiveFrameRecord.Kind) -> Int { frames.filter { $0.kind == kind }.count }
    var audioTags: [Int] { frames.compactMap(\.tag) }
    var totalBytes: Int { frames.reduce(0) { $0 + $1.text.utf8.count } }

    func start() async throws -> URL {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.setClientRequestHandler(queue) { [weak self] _, headers in
            var map: [String: String] = [:]
            for h in headers { map[h.name.lowercased()] = h.value }
            self?.state.withLock { $0.headers.append(map) }
            return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        let params = loopback(NWParameters.tcp)
        params.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
        self.listener = listener
        let port = try await startListener(listener, queue: queue)
        return URL(string: "ws://127.0.0.1:\(port)/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
    }

    func stop() {
        listener?.cancel()
        queue.sync { conns.forEach { $0.cancel() } }
    }

    private func accept(_ c: NWConnection) {
        state.withLock { $0.connections += 1 }
        conns.append(c)
        c.start(queue: queue)
        receive(c)
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, context, _, error in
            guard let self, error == nil else { return }
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if meta?.opcode == .close { return }
            if let data, meta?.opcode == .text || meta?.opcode == .binary {
                self.handle(String(decoding: data, as: UTF8.self), on: c)
            }
            self.receive(c)
        }
    }

    private func handle(_ text: String, on c: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        var kind = LiveFrameRecord.Kind.other
        var tag: Int?
        if obj["setup"] != nil {
            kind = .setup
        } else if let rt = obj["realtimeInput"] as? [String: Any] {
            if let audio = rt["audio"] as? [String: Any], let b64 = audio["data"] as? String, let pcm = Data(base64Encoded: b64) {
                kind = .audio
                if pcm.count >= 2 {
                    let v = Int16(bitPattern: UInt16(pcm[pcm.startIndex]) | UInt16(pcm[pcm.startIndex + 1]) << 8)
                    tag = Int((Double(v) / 32_767 * 1_000).rounded())
                }
            } else if rt["audioStreamEnd"] != nil {
                kind = .audioStreamEnd
            }
        } else if obj["contextUpdate"] != nil {
            kind = .contextUpdate
        }
        let (audioCount, linesSent) = state.withLock { s -> (Int, Int) in
            s.frames.append(LiveFrameRecord(kind: kind, text: text, tag: tag))
            if kind == .audio { s.audio += 1 }
            return (s.audio, s.sentLines)
        }
        if kind == .setup { send(#"{"setupComplete":{}}"#, on: c) }
        if kind == .audio {
            for event in timeline where event.afterAudioFrames == audioCount {
                for m in event.messages { send(m, on: c) }
            }
        }
        guard kind == .audio, linesSent < script.count, audioCount >= script[linesSent].afterAudioFrames else { return }
        let line = script[linesSent]
        state.withLock { $0.sentLines += 1 }
        // 발화마다 떨어진 서버 오프셋을 붙여 각각 별도 행이 되게 합니다.
        let start = Double(linesSent * 10), end = start + 2.5
        send(Self.json(["serverContent": ["inputTranscription": [
            "text": line.source, "languageCode": line.language,
            "startOffset": "\(start)s", "endOffset": "\(end)s"]]]), on: c)
        send(Self.json(["serverContent": ["outputTranscription": ["text": line.translation]]]), on: c)
        send(Self.json(["serverContent": ["turnComplete": true]]), on: c)
    }

    private func send(_ text: String, on c: NWConnection) {
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "t", metadata: [meta])
        c.send(content: Data(text.utf8), contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
    }

    static func json(_ o: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), as: UTF8.self)
    }
}

/// Decisions API 모의 서버. 기본은 첫 후보(use_01)를 높은 확신도로 채택합니다.
final class MockDecisionServer: @unchecked Sendable {
    struct Request: Sendable {
        let line: String
        let headers: [String: String]
        let body: Data
        var json: [String: Any] { ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:] }
        var bodyText: String { String(decoding: body, as: UTF8.self) }
    }

    private let queue = DispatchQueue(label: "maru.tests.decisions")
    private let state = Mutex<(requests: [Request], held: [NWConnection])>(([], []))
    private let holdFlag = Mutex(false)
    private var listener: NWListener?
    var answerBody = #"{"answers":{"word":{"type":"choice","choice":"use_01","confidence":0.97}}}"#

    var requests: [Request] { state.withLock { $0.requests } }

    /// true 면 응답을 보류합니다 (요청 진행 중 상태 재현). release() 로 한꺼번에 응답.
    func hold(_ on: Bool) { holdFlag.withLock { $0 = on } }

    func release() {
        let held = state.withLock { s -> [NWConnection] in defer { s.held.removeAll() }; return s.held }
        for c in held { respond(c) }
    }

    func start() async throws -> URL {
        let listener = try NWListener(using: loopback(NWParameters.tcp))
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        self.listener = listener
        let port = try await startListener(listener, queue: queue)
        return URL(string: "http://127.0.0.1:\(port)/v1beta/decisions")!
    }

    func stop() { listener?.cancel() }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let r = Self.parse(buffer) {
                let holding = self.holdFlag.withLock { $0 }
                self.state.withLock { s in
                    s.requests.append(r)
                    if holding { s.held.append(c) }
                }
                if !holding { self.respond(c) }
            } else if error == nil, !done {
                self.read(c, buffer)
            } else {
                c.cancel()
            }
        }
    }

    private func respond(_ c: NWConnection) {
        let body = Data(answerBody.utf8)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    private static func parse(_ data: Data) -> Request? {
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<sep.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let line = lines.removeFirst()
        var headers: [String: String] = [:]
        for h in lines {
            guard let colon = h.firstIndex(of: ":") else { continue }
            headers[h[..<colon].lowercased()] = h[h.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[sep.upperBound...]
        guard body.count >= length else { return nil }
        return Request(line: line, headers: headers, body: Data(body.prefix(length)))
    }
}
