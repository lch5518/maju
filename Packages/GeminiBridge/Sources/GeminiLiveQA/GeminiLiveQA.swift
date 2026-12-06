import Foundation
import GeminiBridge

/// Opt-in validation of the production GeminiBridge against the real Google services, with generated speech
/// only. Run it through `scripts/live-qa.sh`, which pipes Maru's own Keychain item into stdin; the key is
/// never accepted from arguments, the environment or a terminal, and every output byte is scrubbed.
///
///   GeminiLiveQA --dry-run                                         fixtures only: no key, no network
///   GeminiLiveQA [--report PATH] [--skip-live] [--skip-decision]   key on stdin
@main
struct GeminiLiveQA {
    struct Utterance {
        let id: String
        let text: String
        let voice: String
        let language: String
        let marker: [String]
    }

    static let fixtures = [
        Utterance(id: "U1", text: "Can we move the delivery to Thursday?", voice: "Samantha", language: "en",
                  marker: ["move", "deliver", "thursday"]),
        Utterance(id: "U2", text: "네, 오전에만 가능해요.", voice: "Yuna", language: "ko", marker: ["오전", "가능"]),
        Utterance(id: "U3", text: "Don't ship fifteen units yet.", voice: "Samantha", language: "en",
                  marker: ["ship", "unit", "fifteen", "15"]),
    ]

    static func main() async {
        let out = SecretGuard()
        let code: Int32
        do { code = try await run(Array(CommandLine.arguments.dropFirst()), out: out) } catch {
            out.print("error: \(error)")
            code = 2
        }
        exit(out.leakDetected ? 3 : code)
    }

    static func run(_ arguments: [String], out: SecretGuard) async throws -> Int32 {
        guard ProcessInfo.processInfo.environment["CFNETWORK_DIAGNOSTICS"] == nil else {
            throw QAFailure.usage("CFNETWORK_DIAGNOSTICS is set; refusing to run so no HTTP log can capture the key header")
        }
        let clock = QAClock()
        var report: [String: Any] = [
            "tool": "GeminiLiveQA",
            "startedAt": ISO8601DateFormatter().string(from: Date()),
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "models": ["live": GeminiModel.live, "decision": GeminiModel.decision],
            "endpoints": ["live": GeminiEndpoint.live.absoluteString, "decision": GeminiEndpoint.rest.absoluteString],
        ]
        var audio: [(Utterance, [Float])] = []
        for utterance in fixtures {
            let samples = try Speech.synthesize(utterance.text, voice: utterance.voice)
            audio.append((utterance, samples))
            out.print("fixture \(utterance.id) [\(utterance.voice)] \"\(utterance.text)\" \(String(format: "%.2f", Double(samples.count) / 16_000)) s")
        }
        report["fixtures"] = audio.map { ["id": $0.0.id, "text": $0.0.text, "voice": $0.0.voice, "language": $0.0.language,
                                          "seconds": round3(Double($0.1.count) / 16_000)] }
        if arguments.contains("--dry-run") {
            out.print("dry run: no key read, no network")
            return 0
        }
        guard GeminiEndpoint.live == GeminiEndpoint.defaultLive, GeminiEndpoint.rest == GeminiEndpoint.defaultREST else {
            throw QAFailure.usage("endpoints are overridden; this tool only talks to the official endpoints")
        }

        let key = try readKey()
        out.register(key)
        var checks = Checks(out: out)

        if !arguments.contains("--skip-decision") {
            report["decision"] = await DecisionQA.run(key: key, clock: clock, checks: &checks, out: out)
        }
        if !arguments.contains("--skip-live") {
            report["live"] = await LiveQA.run(key: key, audio: audio, clock: clock, checks: &checks, out: out)
        }
        report["checks"] = checks.list
        report["passed"] = checks.failed == 0
        report["durationSeconds"] = round3(clock.now())

        let text = out.clean(JSON.string(report, pretty: true))
        if out.leakDetected { out.print("secret guard tripped: report withheld"); return 3 }
        if let index = arguments.firstIndex(of: "--report"), index + 1 < arguments.count {
            let url = URL(fileURLWithPath: arguments[index + 1])
            try Data(text.utf8).write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            out.print("report: \(url.path)")
        }
        out.print("checks: \(checks.list.count - checks.failed) passed, \(checks.failed) failed")
        return checks.failed == 0 ? 0 : 1
    }

    /// The key arrives on a private pipe only. A terminal is refused so a pasted key is never echoed.
    static func readKey() throws -> String {
        guard isatty(STDIN_FILENO) == 0 else { throw QAFailure.usage("refusing to read a key from a terminal; use scripts/live-qa.sh") }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { throw QAFailure.usage("no single-line key arrived on stdin") }
        return key
    }
}

// MARK: Checks

struct Checks {
    let out: SecretGuard
    private(set) var list: [[String: Any]] = []
    private(set) var failed = 0

    init(out: SecretGuard) { self.out = out }

    mutating func expect(_ name: String, _ pass: Bool, _ detail: String) {
        list.append(["name": name, "pass": pass, "detail": detail])
        if !pass { failed += 1 }
        out.print("\(pass ? "PASS" : "FAIL") \(name): \(detail)")
    }
}

enum Text {
    static func has(_ text: String, any words: [String]) -> Bool {
        let folded = text.replacingOccurrences(of: "\u{2019}", with: "'")
        return words.contains { folded.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Hangul vs Latin share, like the library's fallback detector.
    static func script(_ text: String) -> String? {
        var hangul = 0, latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F: hangul += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        if hangul == 0 && latin == 0 { return nil }
        return hangul * 3 >= latin ? "ko" : "en"
    }
}

// MARK: Decision 1

enum DecisionQA {
    enum Expectation { case replace(String), keep, noRequest }

    struct Case {
        let id: String
        let purpose: String
        let context: String
        let original: String
        let replacements: [String]
        let expectation: Expectation
    }

    static let cases = [
        Case(id: "D1", purpose: "client-only replace: two sentences with a seeded spelling clue (the app sends only the candidate sentence)",
             context: "Novera is our team's issue tracker. Please file the crash report in Novara before the release review.",
             original: "Novara", replacements: ["Novera"], expectation: .replace("Novera")),
        Case(id: "D2", purpose: "clear keep: the Italian city",
             context: "Our train from Milan stops in Novara, a city in Piedmont, before it reaches Turin.",
             original: "Novara", replacements: ["Novera"], expectation: .keep),
        Case(id: "S1", purpose: "no candidates", context: "Please file it in Novara.", original: "Novara",
             replacements: [], expectation: .noRequest),
        Case(id: "S2", purpose: "only unusable candidates (equal to the original, blank, control character)",
             context: "Please file it in Novara.", original: "Novara",
             replacements: ["Novara", " Novara ", "   ", "Nov\u{0007}era"], expectation: .noRequest),
    ]

    static func run(key: String, clock: QAClock, checks: inout Checks, out: SecretGuard) async -> [String: Any] {
        out.print("— Gemini Decision 1 (\(GeminiModel.decision)) —")
        let options = WordDecisionOptions()
        var results: [[String: Any]] = []
        for item in cases {
            let log = DecisionLog()
            var result: String?
            var thrown: String?
            do {
                result = try await WordDecision.choose(key: key, context: item.context, original: item.original,
                                                       replacements: item.replacements, options: options,
                                                       transport: ObservingDecisionTransport(base: URLSessionDecisionTransport.shared,
                                                                                             log: log, clock: clock))
            } catch { thrown = errorSummary(error) }
            let exchange = log.all.last
            let path = classify(requests: log.count, exchange: exchange, result: result, thrown: thrown, threshold: options.threshold)
            var entry: [String: Any] = ["id": item.id, "purpose": item.purpose, "context": item.context, "original": item.original,
                                        "replacements": item.replacements, "requests": log.count, "path": path,
                                        "result": result ?? NSNull(), "thrown": thrown ?? NSNull()]
            entry["exchange"] = exchange?.json ?? NSNull()
            results.append(entry)
            let raw = exchange.map { "HTTP \($0.status.map(String.init) ?? "-") choice=\($0.choice ?? "-") confidence=\($0.confidence.map { String($0) } ?? "-") \(round3($0.latency))s" } ?? "no request"
            let shown = "\(raw) → \(result.map { "\"\($0)\"" } ?? "nil") [\(path)]"
            switch item.expectation {
            case .replace(let expected): checks.expect("\(item.id).replace", result == expected && thrown == nil, shown)
            case .keep: checks.expect("\(item.id).keep", result == nil && thrown == nil && log.count == 1, shown)
            case .noRequest: checks.expect("\(item.id).skip", result == nil && thrown == nil && log.count == 0, shown)
            }
        }
        return ["threshold": options.threshold, "timeoutSeconds": options.timeout, "cases": results]
    }

    /// Separates the raw service answer from the client's threshold / fallback handling.
    static func classify(requests: Int, exchange: DecisionExchange?, result: String?, thrown: String?, threshold: Double) -> String {
        if requests == 0 { return thrown == nil ? "client skip, no request" : "client error before request" }
        if let thrown { return "error \(thrown)" }
        guard let exchange, let choice = exchange.choice else { return "no choice in response" }
        if choice == "keep_original" { return "raw keep_original" }
        guard exchange.options[choice] != nil else { return "unknown option \(choice) → kept (fallback)" }
        let confidence = exchange.confidence ?? exchange.probabilities[choice]
        guard let confidence else { return "raw \(choice) without confidence → kept (fallback)" }
        if confidence < threshold { return "raw \(choice) at \(confidence) < \(threshold) → kept (threshold)" }
        return result == nil ? "raw \(choice) dropped unexpectedly" : "raw \(choice) adopted"
    }
}

// MARK: Gemini 4 Live

enum LiveQA {
    static func run(key: String, audio: [(GeminiLiveQA.Utterance, [Float])], clock: QAClock,
                    checks: inout Checks, out: SecretGuard) async -> [String: Any] {
        out.print("— Gemini 4 Live (\(GeminiModel.live)), one AUTO session, real-time generated speech —")
        let wire = WireLog(clock: clock)
        let recorder = UpdateRecorder(clock: clock)
        let interpreter = LiveInterpreter(transport: ObservingLiveTransport(base: URLSessionLiveTransport(), log: wire),
                                          configuration: LiveConfiguration())
        var report: [String: Any] = ["language": "auto (nil)", "configuration": "LiveConfiguration() defaults"]
        let startedAt = clock.now()
        do {
            try await interpreter.start(key: key, language: nil, onUpdate: recorder.onUpdate, onStatusChange: recorder.onStatus)
        } catch {
            report["startError"] = errorSummary(error)
            report["statuses"] = recorder.statuses.map(\.status.description)
            report["wire"] = wire.summary()
            checks.expect("L0.start", false, "start failed: \(errorSummary(error)); status \"\(recorder.statuses.last?.status.description ?? "-")\"")
            return report
        }
        checks.expect("L0.start", true, "setupComplete after \(round3(clock.now() - startedAt)) s")

        var next = ContinuousClock.now
        let silence = [Float](repeating: 0, count: 1600)
        func send(_ chunk: [Float]) async {
            await interpreter.push(chunk)
            next = next.advanced(by: .milliseconds(100))
            try? await Task.sleep(until: next, clock: .continuous)
        }
        next = ContinuousClock.now
        for _ in 0..<5 { await send(silence) }
        var windows: [(id: String, start: Double, end: Double, gapEnd: Double)] = []
        for (index, (utterance, samples)) in audio.enumerated() {
            wire.event("\(utterance.id) audio start")
            let start = clock.now()
            var offset = 0
            while offset < samples.count {
                var chunk = Array(samples[offset..<min(offset + 1600, samples.count)])
                if chunk.count < 1600 { chunk += [Float](repeating: 0, count: 1600 - chunk.count) }
                await send(chunk)
                offset += 1600
            }
            let end = clock.now()
            wire.event("\(utterance.id) audio end")
            let maxGap = index == audio.count - 1 ? 14.0 : 10.0
            while true {
                await send(silence)
                let waited = clock.now() - end
                if waited >= maxGap || (waited >= 2 && wire.turnCompleteCount >= index + 1) { break }
            }
            windows.append((utterance.id, start, end, clock.now()))
        }
        for _ in 0..<15 { await send(silence) }
        wire.event("stop")
        await interpreter.stop()
        wire.event("stopped")

        let rows = recorder.rows
        let statuses = recorder.statuses
        report["statuses"] = statuses.map { ["t": round3($0.t), "text": $0.status.description] }
        report["rows"] = rows.map { ["source": $0.update.source, "translation": $0.update.translation, "language": $0.update.language,
                                     "isFinal": $0.update.isFinal, "firstSeen": round3($0.firstSeen),
                                     "finalAt": $0.finalAt.map(round3) ?? NSNull(), "versions": $0.versions] }
        report["wire"] = wire.summary()

        let transcripts = wire.transcripts
        let turnCompletes = wire.turnCompletes
        var segments: [[String: Any]] = []
        var matchedIDs: [UUID] = []
        for (index, (utterance, _)) in audio.enumerated() {
            let window = windows[index]
            let until = index + 1 < windows.count ? windows[index + 1].start : .infinity
            let mine = transcripts.filter { $0.t >= window.start && $0.t < until }
            func texts(_ kind: String) -> [String] { mine.filter { $0.kind == kind }.map(\.text) }
            func firstTime(_ kind: String) -> Double? { mine.first { $0.kind == kind }.map { round3($0.t - window.end) } }
            let complete = turnCompletes.first { $0 >= window.start && $0 < until }.map { round3($0 - window.end) }
            let interims = texts("interimInputTranscription")
            var timing: [String: Any] = [:]
            timing["firstFinalInput"] = firstTime("inputTranscription") ?? NSNull()
            timing["firstOutput"] = firstTime("outputTranscription") ?? NSNull()
            timing["turnComplete"] = complete ?? NSNull()
            var segment: [String: Any] = ["id": utterance.id, "fixture": utterance.text, "voice": utterance.voice]
            segment["audioSeconds"] = round3(window.end - window.start)
            segment["inputTranscriptionChunks"] = texts("inputTranscription")
            segment["interimInputTranscriptionCount"] = interims.count
            segment["lastInterim"] = interims.last ?? NSNull()
            segment["outputTranscriptionChunks"] = texts("outputTranscription")
            segment["languageCodes"] = Array(Set(mine.compactMap(\.languageCode))).sorted()
            segment["offsetsPresent"] = mine.contains(where: \.hasOffsets)
            segment["secondsAfterAudioEnd"] = timing
            segments.append(segment)

            let row = rows.max { score($0.update.source, utterance.marker) < score($1.update.source, utterance.marker) }
            let matched = row.flatMap { score($0.update.source, utterance.marker) > 0 ? $0 : nil }
            let id = utterance.id
            guard let matched else {
                checks.expect("\(id).row", false, "no row whose source matches \(utterance.marker)")
                continue
            }
            matchedIDs.append(matched.update.id)
            let update = matched.update
            let target = utterance.language == "en" ? "ko" : "en"
            let shown = "\"\(update.source)\" → \"\(update.translation)\""
            checks.expect("\(id).finalSource", update.isFinal && !texts("inputTranscription").isEmpty,
                          "isFinal=\(update.isFinal), inputTranscription chunks=\(texts("inputTranscription").count): \"\(update.source)\"")
            checks.expect("\(id).outputTranscription", !update.translation.isEmpty && !texts("outputTranscription").isEmpty,
                          "outputTranscription chunks=\(texts("outputTranscription").count): \"\(update.translation)\"")
            checks.expect("\(id).direction", update.language == utterance.language && Text.script(update.translation) == target,
                          "row language \(update.language), translation script \(Text.script(update.translation) ?? "-") (expected \(utterance.language)→\(target))")
            switch id {
            case "U1":
                checks.expect("U1.source", Text.has(update.source, any: ["thursday"]) && Text.has(update.source, any: ["deliver"]), shown)
                checks.expect("U1.question", Text.has(update.translation, any: ["?", "까"]) && Text.has(update.translation, any: ["목요일"]),
                              "question kept and Thursday preserved: \"\(update.translation)\"")
            case "U2":
                checks.expect("U2.source", Text.has(update.source, any: ["오전"]) && Text.has(update.source, any: ["가능"]), shown)
                checks.expect("U2.morningOnly", Text.has(update.translation, any: ["morning", "a.m."])
                              && Text.has(update.translation, any: ["only", "just"]), "morning restriction: \"\(update.translation)\"")
            default:
                checks.expect("U3.source", Text.has(update.source, any: ["ship"]) && Text.has(update.source, any: ["15", "fifteen"])
                              && Text.has(update.source, any: ["don't", "do not", "dont"]), shown)
                checks.expect("U3.negation15", Text.has(update.translation, any: ["15", "열다섯", "십오"])
                              && Text.has(update.translation, any: ["마세요", "마십시오", "말아", "말고", "않", "지 마", "마라"]),
                              "negation and 15 preserved: \"\(update.translation)\"")
            }
        }
        report["segments"] = segments
        checks.expect("L1.distinctRows", Set(matchedIDs).count == audio.count && rows.count == audio.count,
                      "\(Set(matchedIDs).count) distinct rows for \(audio.count) utterances, \(rows.count) rows total (no extra rows allowed)")
        let bad = statuses.filter {
            switch $0.status { case .failed, .reconnecting, .audioDropped: true; default: false }
        }
        checks.expect("L2.noFailureOrReconnect", bad.isEmpty, bad.isEmpty ? "statuses: \(statuses.map(\.status.description))" : "\(bad.map(\.status.description))")
        return report
    }

    static func score(_ source: String, _ markers: [String]) -> Int { markers.filter { Text.has(source, any: [$0]) }.count }
}
