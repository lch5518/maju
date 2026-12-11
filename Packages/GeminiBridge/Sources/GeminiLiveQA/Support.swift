import Foundation
import GeminiBridge

// Plumbing for the opt-in live-service QA run (not linked into the app): a clock, a secret guard for every
// byte of output, generated speech, and pass-through observers around the production transports.
// Evidence is allowlisted: transcripts of the deliberate fixtures, Decision choice/confidence, message
// counts, HTTP status, timing and content-type. Resumption handles, correlation IDs, other headers and
// whole server envelopes are never kept. The observers do not alter what GeminiBridge sends or receives.

final class QAClock: Sendable {
    let origin = ContinuousClock.now

    func now() -> Double {
        let parts = origin.duration(to: .now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

func round3(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

/// Scrubs output. Any 12-character window of a registered secret is replaced and flagged; a flagged run
/// exits with status 3 and writes no report.
final class SecretGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [String] = []
    private var leaked = false

    var leakDetected: Bool { lock.withLock { leaked } }

    func register(_ secret: String) {
        let characters = Array(secret)
        let width = min(12, characters.count)
        guard width > 0 else { return }
        lock.withLock {
            for start in 0...(characters.count - width) { windows.append(String(characters[start..<(start + width)])) }
        }
    }

    func clean(_ text: String) -> String {
        lock.withLock {
            var output = text
            for window in windows where output.contains(window) {
                leaked = true
                output = output.replacingOccurrences(of: window, with: "•••")
            }
            return output
        }
    }

    func print(_ text: String) { FileHandle.standardOutput.write(Data((clean(text) + "\n").utf8)) }
}

enum JSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func string(_ value: Any, pretty: Bool = false) -> String {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { options.insert(.prettyPrinted) }
        let data = (try? JSONSerialization.data(withJSONObject: value, options: options)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Error case and numeric code only (server reason text is left to the app's own status line).
func errorSummary(_ error: any Error) -> String {
    guard let error = error as? GeminiBridgeError else { return String(describing: type(of: error)) }
    switch error {
    case .closed(let code, _): return "closed(\(code))"
    case .httpStatus(let status, let code): return "httpStatus(\(status), \(code ?? "-"))"
    case .invalidRequest(let code): return "invalidRequest(\(code ?? "-"))"
    case .connectionFailed(let reason): return "connectionFailed(\(reason))"
    default: return "\(error)"
    }
}

// MARK: Generated speech

enum QAFailure: Error, CustomStringConvertible {
    case synthesis(String)
    case usage(String)

    var description: String {
        switch self {
        case .synthesis(let detail): return "speech synthesis failed: \(detail)"
        case .usage(let detail): return detail
        }
    }
}

/// `/usr/bin/say` renders a named system voice as mono 16 kHz LEI16 into a private 0700 directory that is
/// removed right away. The child's stdin is /dev/null, so it can never read the key pipe. Nothing is played.
enum Speech {
    static func synthesize(_ text: String, voice: String) throws -> [Float] {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "maju-live-qa-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "speech.wav")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-o", file.path, "--file-format=WAVE", "--data-format=LEI16@16000", text]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw QAFailure.synthesis("say -v \(voice) exited \(process.terminationStatus)") }
        return try mono16k(Data(contentsOf: file))
    }

    /// RIFF walk; requires PCM, mono, 16 kHz, 16-bit.
    static func mono16k(_ data: Data) throws -> [Float] {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        func tag(_ at: Int) -> String { String(decoding: bytes[at..<(at + 4)], as: UTF8.self) }
        guard bytes.count >= 12, tag(0) == "RIFF", tag(8) == "WAVE" else { throw QAFailure.synthesis("not RIFF/WAVE") }
        var offset = 12
        var formatOK = false
        while offset + 8 <= bytes.count {
            let size = u32(offset + 4), body = offset + 8
            if tag(offset) == "fmt ", body + 16 <= bytes.count {
                formatOK = u16(body) == 1 && u16(body + 2) == 1 && u32(body + 4) == 16_000 && u16(body + 14) == 16
                guard formatOK else { throw QAFailure.synthesis("unexpected WAV format") }
            } else if tag(offset) == "data", formatOK {
                let end = min(body + size, bytes.count)
                return stride(from: body, to: end - 1, by: 2).map {
                    Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768
                }
            }
            offset = body + size + (size & 1)
        }
        throw QAFailure.synthesis("no PCM data")
    }
}

// MARK: Live observer

/// Counts what crossed the real WebSocket and keeps only the transcription text of the fixtures.
final class WireLog: @unchecked Sendable {
    struct Transcript: Sendable {
        let t: Double
        let kind: String
        let text: String
        let languageCode: String?
        let hasOffsets: Bool
    }

    private let lock = NSLock()
    private let clock: QAClock
    private var counters: [String: Int] = [:]
    private var transcriptList: [Transcript] = []
    private var turnCompleteList: [Double] = []
    private var eventList: [(t: Double, name: String)] = []
    private var setupFieldNames: [String] = []
    private var usage: [String: Int] = [:]

    init(clock: QAClock) { self.clock = clock }

    var turnCompleteCount: Int { lock.withLock { turnCompleteList.count } }
    var turnCompletes: [Double] { lock.withLock { turnCompleteList } }
    var transcripts: [Transcript] { lock.withLock { transcriptList } }

    func event(_ name: String) { lock.withLock { eventList.append((clock.now(), name)) } }

    func sent(_ text: String) {
        lock.withLock {
            if text.hasPrefix("{\"realtimeInput\":{\"audio\"") { counters["sent.realtimeInput.audio", default: 0] += 1; return }
            guard let object = JSON.object(Data(text.utf8)) else { counters["sent.unparsed", default: 0] += 1; return }
            for (key, value) in object {
                counters["sent.\(key)", default: 0] += 1
                if key == "setup", let setup = value as? [String: Any] {
                    setupFieldNames = setup.keys.sorted()
                    if setup["sessionResumption"].flatMap({ ($0 as? [String: Any])?["handle"] }) != nil {
                        counters["sent.setup.withResumptionHandle", default: 0] += 1
                    }
                }
            }
        }
    }

    func received(_ frame: LiveFrame) {
        let raw: Data
        switch frame {
        case .text(let text): raw = Data(text.utf8)
        case .binary(let data): raw = data
        }
        let now = clock.now()
        lock.withLock {
            counters[frame.isText ? "recv.textFrames" : "recv.binaryFrames", default: 0] += 1
            guard let object = JSON.object(raw) else { counters["recv.unparsed", default: 0] += 1; return }
            for key in object.keys { counters["recv.\(key)", default: 0] += 1 }
            if let update = object["sessionResumptionUpdate"] as? [String: Any], update["resumable"] as? Bool == true {
                counters["recv.sessionResumptionUpdate.resumable", default: 0] += 1
            }
            if let metadata = object["usageMetadata"] as? [String: Any] {
                for name in ["promptTokenCount", "responseTokenCount", "totalTokenCount"] {
                    if let value = metadata[name] as? Int { usage[name] = value }
                }
            }
            guard let content = object["serverContent"] as? [String: Any] else { return }
            for key in content.keys { counters["recv.serverContent.\(key)", default: 0] += 1 }
            for kind in ["interimInputTranscription", "inputTranscription", "outputTranscription"] {
                guard let item = content[kind] as? [String: Any], let text = item["text"] as? String else { continue }
                transcriptList.append(Transcript(t: now, kind: kind, text: text, languageCode: item["languageCode"] as? String,
                                                 hasOffsets: item["startOffset"] != nil || item["endOffset"] != nil))
            }
            if content["turnComplete"] as? Bool == true { turnCompleteList.append(now) }
        }
    }

    func summary() -> [String: Any] {
        lock.withLock {
            ["counts": counters, "setupFields": setupFieldNames, "lastUsageMetadata": usage,
             "events": eventList.map { ["t": round3($0.t), "name": $0.name] }]
        }
    }
}

extension LiveFrame {
    var isText: Bool { if case .text = self { true } else { false } }
}

/// Pass-through around the production `URLSessionLiveTransport`.
struct ObservingLiveTransport: LiveTransport {
    let base: any LiveTransport
    let log: WireLog

    func connect(_ request: URLRequest) async throws -> any LiveConnection {
        let keyInQuery = URLComponents(url: request.url ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: false)?
            .queryItems?.contains { $0.name == "key" } ?? false
        log.event("connect keyInQuery=\(keyInQuery) keyHeader=\(request.value(forHTTPHeaderField: "x-goog-api-key") != nil)")
        do {
            let connection = try await base.connect(request)
            log.event("handshake ok")
            return ObservingLiveConnection(base: connection, log: log)
        } catch {
            log.event("handshake failed: \(errorSummary(error))")
            throw error
        }
    }
}

final class ObservingLiveConnection: LiveConnection, @unchecked Sendable {
    let base: any LiveConnection
    let log: WireLog

    init(base: any LiveConnection, log: WireLog) {
        self.base = base
        self.log = log
    }

    func send(_ text: String) async throws {
        log.sent(text)
        do { try await base.send(text) } catch {
            log.event("send failed: \(errorSummary(error))")
            throw error
        }
    }

    func receive() async throws -> LiveFrame {
        do {
            let frame = try await base.receive()
            log.received(frame)
            return frame
        } catch {
            log.event("receive ended: \(errorSummary(error))")
            throw error
        }
    }

    func close() async {
        log.event("client close")
        await base.close()
    }
}

/// Interpreter callbacks with times.
final class UpdateRecorder: @unchecked Sendable {
    struct Row {
        let update: LiveUpdate
        let firstSeen: Double
        let finalAt: Double?
        let versions: Int
    }

    private let lock = NSLock()
    private let clock: QAClock
    private var updates: [(t: Double, update: LiveUpdate)] = []
    private var statusList: [(t: Double, status: LiveStatus)] = []

    init(clock: QAClock) { self.clock = clock }

    var onUpdate: @Sendable (LiveUpdate) -> Void { { [self] update in lock.withLock { updates.append((clock.now(), update)) } } }
    var onStatus: @Sendable (LiveStatus) -> Void { { [self] status in lock.withLock { statusList.append((clock.now(), status)) } } }
    var statuses: [(t: Double, status: LiveStatus)] { lock.withLock { statusList } }

    /// Latest version of each row in first-seen order.
    var rows: [Row] {
        let all = lock.withLock { updates }
        var order: [UUID] = []
        var latest: [UUID: LiveUpdate] = [:]
        var first: [UUID: Double] = [:]
        var final: [UUID: Double] = [:]
        var versions: [UUID: Int] = [:]
        for (t, update) in all {
            if latest[update.id] == nil { order.append(update.id); first[update.id] = t }
            latest[update.id] = update
            versions[update.id, default: 0] += 1
            if update.isFinal, final[update.id] == nil { final[update.id] = t }
        }
        return order.compactMap { id in latest[id].map { Row(update: $0, firstSeen: first[id] ?? 0, finalAt: final[id], versions: versions[id] ?? 0) } }
    }
}

// MARK: Decision observer

/// One Decisions exchange, allowlisted: no header values, no message text, no envelope beyond the answer.
struct DecisionExchange: Sendable {
    var latency = 0.0
    var endpoint = ""
    var keyInQuery = false
    var keyHeader = false
    var options: [String: String] = [:]
    var status: Int?
    var contentType: String?
    var responseFields: [String] = []
    var choice: String?
    var confidence: Double?
    var probabilities: [String: Double] = [:]
    var errorCode: String?
    var errorStatus: String?
    var errorReasons: [String] = []
    var transportError: String?

    var json: [String: Any] {
        var out: [String: Any] = ["latencySeconds": round3(latency), "endpoint": endpoint, "keyInQuery": keyInQuery,
                                  "keyHeader": keyHeader, "options": options, "responseFields": responseFields,
                                  "probabilities": probabilities, "errorReasons": errorReasons]
        out["status"] = status ?? NSNull()
        out["contentType"] = contentType ?? NSNull()
        out["choice"] = choice ?? NSNull()
        out["confidence"] = confidence ?? NSNull()
        out["errorCode"] = errorCode ?? NSNull()
        out["errorStatus"] = errorStatus ?? NSNull()
        out["transportError"] = transportError ?? NSNull()
        return out
    }
}

final class DecisionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [DecisionExchange] = []
    var count: Int { lock.withLock { list.count } }
    var all: [DecisionExchange] { lock.withLock { list } }
    func add(_ exchange: DecisionExchange) { lock.withLock { list.append(exchange) } }
}

/// Pass-through around the production `URLSessionDecisionTransport`.
struct ObservingDecisionTransport: DecisionTransport {
    let base: any DecisionTransport
    let log: DecisionLog
    let clock: QAClock

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let started = clock.now()
        var exchange = DecisionExchange()
        var target = URLComponents(url: request.url ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: false)
        exchange.keyInQuery = target?.queryItems?.contains { $0.name == "key" } ?? false
        target?.query = nil
        exchange.endpoint = "\(request.httpMethod ?? "?") \(target?.string ?? "?")"
        exchange.keyHeader = request.value(forHTTPHeaderField: "x-goog-api-key") != nil
        if let body = request.httpBody.flatMap(JSON.object),
           let question = (body["questions"] as? [String: Any])?["word"] as? [String: Any] {
            exchange.options = question["criteria"] as? [String: String] ?? [:]
        }
        do {
            let (data, response) = try await base.perform(request)
            exchange.latency = clock.now() - started
            exchange.status = response.statusCode
            exchange.contentType = response.value(forHTTPHeaderField: "Content-Type")
            if let object = JSON.object(data) {
                exchange.responseFields = object.keys.sorted()
                if let answer = (object["answers"] as? [String: Any])?["word"] as? [String: Any] {
                    exchange.choice = answer["choice"] as? String
                    exchange.confidence = answer["confidence"] as? Double
                    exchange.probabilities = answer["probabilities"] as? [String: Double] ?? [:]
                }
                if let error = object["error"] as? [String: Any] {
                    exchange.errorCode = (error["code"]).map { "\($0)" }
                    exchange.errorStatus = error["status"] as? String
                    exchange.errorReasons = (error["details"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
                }
            }
            log.add(exchange)
            return (data, response)
        } catch {
            exchange.latency = clock.now() - started
            exchange.transportError = errorSummary(error)
            log.add(exchange)
            throw error
        }
    }
}
