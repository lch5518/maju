import Foundation
import LocalKit
import Synchronization

/// Evidence harness for docs/LOCAL.md. Commands:
///   install [model …]            product installer: download/adopt + SHA-256 verify into Maru/Models
///                                (no argument: the two Whisper models, as before)
///   recheck <model> <dir> [ids]  Cohere EN/KO recheck on sample WAVs (both transcripts + token probabilities)
///   samples <dir>                synthesize the shared EN/KO samples (say → 16 kHz WAV, no playback)
///   stream <model> <dir> [out]   real-time paced streaming through LocalRecognizer + MacTranslator
///   long <model> <dir>           continuous ~60 s EN and KO (sliding windows/overlap de-dup)
///   silence <model>              45 s of room noise/silence: must produce no captions
///   stop <model> <dir>           stop() mid-utterance: final must arrive before stop returns
///   rtf <model> <dir>            offline decode time per sample (RTF), cold vs warm
///   translate                    MacTranslator checks (isolated 네, 오전 sentences, ...)
@main
struct Bench {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            print("usage: maru-local-bench install|samples|stream|long|silence|stop|rtf|translate ...")
            exit(2)
        }
        do {
            switch cmd {
            case "install": try await install(Array(args.dropFirst()).compactMap(LocalModel.init(rawValue:)))
            case "recheck": try await recheck(model: model(args, 1), dir: url(args, 2), ids: Array(args.dropFirst(3)))
            case "samples": try samples(dir: url(args, 1))
            case "stream": try await stream(model: model(args, 1), dir: url(args, 2), out: args.count > 3 ? URL(fileURLWithPath: args[3]) : nil)
            case "long": try await long(model: model(args, 1), dir: url(args, 2))
            case "silence": try await silence(model: model(args, 1))
            case "stop": try await stopTest(model: model(args, 1), dir: url(args, 2))
            case "rtf": try await rtf(model: model(args, 1), dir: url(args, 2))
            case "translate": try await translate()
            case "short": try await short(model: model(args, 1), dir: url(args, 2))
            case "ne": try await neVariance(model: model(args, 1), dir: url(args, 2))
            case "quit-while-listening": try await quitWhileListening(model: model(args, 1), dir: url(args, 2))
            default: print("unknown command \(cmd)"); exit(2)
            }
        } catch {
            print("ERROR:", error.localizedDescription, error)
            exit(1)
        }
    }

    static func url(_ a: [String], _ i: Int) -> URL { URL(fileURLWithPath: a.count > i ? a[i] : "bench-samples", isDirectory: true) }
    static func model(_ a: [String], _ i: Int) -> LocalModel { LocalModel(rawValue: a.count > i ? a[i] : "turbo") ?? .turbo }
    static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    static func ms(_ s: Double?) -> String { s.map { String(format: "%.0f", $0 * 1000) } ?? "—" }

    // MARK: install

    static func install(_ requested: [LocalModel]) async throws {
        print("models dir:", LocalModels.directory.path)
        for m in requested.isEmpty ? [.turbo, .q5] : requested {
            let t0 = now()
            print("\(m.rawValue): installed before = \(LocalModels.installed(m)) · download \(m.downloadBytes) bytes · resumable \(LocalModels.resumableBytes(m)) bytes")
            let last = Mutex<Double>(0)
            try await LocalModels.install(m) { p in
                let t = now()
                let due = last.withLock { l -> Bool in if t - l >= 10 || p.phase != .downloading { l = t; return true }; return false }
                if due {
                    print(String(format: "  %@ %.1f%% %lld/%lld bytes, files %d/%d, %.0f s", "\(p.phase)", p.fraction * 100,
                                 p.completedBytes, p.totalBytes, p.completedFiles, p.totalFiles, t - t0))
                }
            }
            print("\(m.rawValue): installed after = \(LocalModels.installed(m)) (\(String(format: "%.1f", now() - t0)) s)")
            print("  path:", LocalModels.path(m).path)
            print("  record:", LocalBench.verificationRecord(m)?.replacingOccurrences(of: "\n", with: " ") ?? "none")
        }
    }

    // MARK: recheck

    static func recheck(model: LocalModel, dir: URL, ids: [String]) async throws {
        let info = try await LocalBench.load(model)
        print(String(format: "%@ load %.2f s, warm-up %.2f s · %@", model.rawValue, info.loadSeconds, info.warmupSeconds, info.device))
        let names = ids.isEmpty ? ["ko-yes", "en-yes"] : ids
        for id in names {
            let audio = try Samples.read(dir.appendingPathComponent("\(id).wav"))
            for mode in [nil, "en", "ko"] as [String?] {
                let t0 = now()
                let r = try await LocalBench.transcribe(model, samples: audio, language: mode)
                print(String(format: "%@ %@ %.3f s: ", id, mode ?? "auto", now() - t0) + "\(r.map { "[\($0.language)] \($0.text)" } ?? "nil")")
            }
            let t0 = now()
            let d = try await LocalBench.cohereRecheck(model, samples: audio)
            print(String(format: "%@ recheck %.3f s\n", id, now() - t0) + d)
        }
    }

    // MARK: samples

    static func samples(dir: URL) throws {
        for s in Samples.conversation + [Samples.longEnglish, Samples.longKorean] {
            let u = try Samples.synthesize(s, into: dir)
            let audio = try Samples.read(u)
            let b = Samples.speechBounds(audio)
            print(String(format: "%@  %.2fs (speech %.2f–%.2f)  %@", s.id, Double(audio.count) / 16000, Double(b.start) / 16000, Double(b.end) / 16000, u.path))
        }
    }

    // MARK: streaming

    final class Recorder: Sendable {
        struct Event: Sendable { let t: Double; let update: LocalUpdate }
        struct Translation: Sendable { let t: Double; let id: UUID; let isFinal: Bool; let text: String; let error: String? }
        let events = Mutex<[Event]>([])
        let translations = Mutex<[Translation]>([])
        let translateUpdates: Bool
        init(translate: Bool) { translateUpdates = translate }

        func record(_ u: LocalUpdate) {
            let t = Bench.now()
            let first = events.withLock { ev in
                defer { ev.append(Event(t: t, update: u)) }
                return u.isFinal || !ev.contains { $0.update.id == u.id && !$0.update.isFinal }
            }
            // Translate the first interim and the final of each utterance, as the UI would.
            guard translateUpdates, first, !u.source.isEmpty else { return }
            Task.detached {
                let to = u.language == "ko" ? "en" : "ko"
                do {
                    let tr = try await MacTranslator.translate(u.source, from: u.language, to: to)
                    self.translations.withLock { $0.append(Translation(t: Bench.now(), id: u.id, isFinal: u.isFinal, text: tr, error: nil)) }
                } catch {
                    self.translations.withLock { $0.append(Translation(t: Bench.now(), id: u.id, isFinal: u.isFinal, text: "", error: "\(error)")) }
                }
            }
        }
    }

    struct Row {
        var pass: String
        var sample: Sample
        var firstInterim: Double?
        var firstInterimTranslated: Double?
        var eosToFinal: Double?
        var eosToTranslated: Double?
        var partials = 0
        var finalText = ""
        var language = ""
        var translation = ""
        var missing: [String] = []
        var missingTranslation: [String] = []
        var errorRate = 0.0
        var finals = 0
    }

    /// Streams `audio` (lead noise + sample + tail noise) in 100 ms chunks at real-time pace.
    /// Returns wall-clock times at which the speech onset/end samples were "spoken".
    static func paced(_ rec: LocalRecognizer, audio: [Float], realtime: Bool = true, until: (() -> Bool)? = nil, noise: inout Samples.Noise, maxExtra: Double = 8) async -> Double {
        let chunk = 1600
        let t0 = now()
        var i = 0
        var pushed = 0
        while pushed < audio.count {
            let end = min(audio.count, pushed + chunk)
            if realtime {
                let due = t0 + Double(end) / 16000
                let wait = due - now()
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            }
            await rec.push(Array(audio[pushed..<end]))
            pushed = end
            i += 1
        }
        // Keep the "microphone" running (room noise) until the caller's condition holds.
        if let until {
            var extra = 0
            while !until(), Double(extra) / 16000 < maxExtra {
                let due = t0 + Double(pushed + extra + chunk) / 16000
                let wait = due - now()
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
                await rec.push(noise.next(chunk))
                extra += chunk
            }
        }
        return t0
    }

    static func withNoise(_ speech: [Float], lead: Double, tail: Double, noise: inout Samples.Noise) -> [Float] {
        var out = noise.next(Int(lead * 16000))
        let n = noise.next(speech.count)
        out += zip(speech, n).map { $0 + $1 }
        out += noise.next(Int(tail * 16000))
        return out
    }

    static func stream(model: LocalModel, dir: URL, out: URL?) async throws {
        print("whisper.cpp", LocalBench.whisperVersion, "|", LocalBench.whisperSystemInfo)
        let t0 = now()
        let info = try await LocalBench.load(model)
        let coldLoad = now() - t0
        print(String(format: "model %@ loaded in %.2f s (whisper_init %.2f s) on %@", model.rawValue, coldLoad, info.loadSeconds, info.device))
        for line in info.backendLog.prefix(12) { print("   ", line) }

        let warm0 = now()
        _ = try await MacTranslator.translate("Hello.", from: "en", to: "ko")
        print(String(format: "first MacTranslator call (cold session) %.0f ms", (now() - warm0) * 1000))

        var rows: [Row] = []
        let passes: [(String, Bool)] = [("auto-cold", false), ("auto-warm", false), ("fixed-warm", true)]
        for (pass, fixed) in passes {
            let rec = LocalRecognizer()
            let recorder = Recorder(translate: true)
            try await rec.start(model: model, language: nil) { recorder.record($0) }
            var noise = Samples.Noise(seed: 42)
            for sample in Samples.conversation {
                if fixed { await rec.setLanguage(sample.language) } else { await rec.setLanguage(nil) }
                let speech = try Samples.read(try Samples.synthesize(sample, into: dir))
                let bounds = Samples.speechBounds(speech)
                let lead = 0.8
                let audio = withNoise(speech, lead: lead, tail: 1.2, noise: &noise)
                let before = recorder.events.withLock { $0.count }
                let tBefore = recorder.translations.withLock { $0.count }
                let start = await paced(rec, audio: audio, until: {
                    let ev = recorder.events.withLock { Array($0[before...]) }
                    guard let final = ev.first(where: { $0.update.isFinal }) else { return false }
                    return recorder.translations.withLock { $0[tBefore...].contains { $0.id == final.update.id && $0.isFinal } } || final.update.source.isEmpty
                }, noise: &noise)
                try? await Task.sleep(nanoseconds: 300_000_000)
                let onset = start + (lead + Double(bounds.start) / 16000)
                let eos = start + (lead + Double(bounds.end) / 16000)
                let ev = recorder.events.withLock { Array($0[before...]) }
                let trs = recorder.translations.withLock { Array($0[tBefore...]) }
                var row = Row(pass: pass, sample: sample)
                let finals = ev.filter { $0.update.isFinal && !$0.update.source.isEmpty }
                row.finals = finals.count
                if let p = ev.first(where: { !$0.update.isFinal }) {
                    row.firstInterim = p.t - onset
                    row.firstInterimTranslated = trs.first(where: { $0.id == p.update.id && !$0.isFinal }).map { $0.t - onset }
                }
                row.partials = ev.filter { !$0.update.isFinal }.count
                if let f = finals.last {
                    row.eosToFinal = f.t - eos
                    row.finalText = finals.map(\.update.source).joined(separator: " ")
                    row.language = f.update.language
                    if let tr = trs.last(where: { $0.id == f.update.id && $0.isFinal }) {
                        row.eosToTranslated = tr.t - eos
                        row.translation = tr.error ?? tr.text
                    }
                }
                row.missing = Score.missing(row.finalText, sample.mustHave)
                row.missingTranslation = Score.missing(row.translation, sample.translationMustHave)
                row.errorRate = Score.errorRate(sample.text, row.finalText, language: sample.language)
                rows.append(row)
                print(String(format: "[%@ %@] %@ lang=%@ interim=%@ms interimTr=%@ms eos→final=%@ms eos→translated=%@ms partials=%d finals=%d %@=%.2f",
                             model.rawValue, pass, sample.id, row.language, ms(row.firstInterim), ms(row.firstInterimTranslated),
                             ms(row.eosToFinal), ms(row.eosToTranslated), row.partials, row.finals,
                             sample.language == "ko" ? "CER" : "WER", row.errorRate))
                print("    src: \(row.finalText)")
                print("    tr : \(row.translation)")
                if !row.missing.isEmpty || !row.missingTranslation.isEmpty {
                    print("    MISSING src=\(row.missing) tr=\(row.missingTranslation)")
                }
            }
            await rec.stop()
            print("  stats:", await rec.currentStats)
        }

        // Markdown table for docs/LOCAL.md
        var md = "| model | pass | sample | lang | first interim | first interim translated | EOS→final | EOS→translated | WER/CER | missing (source) | missing (translation) |\n|---|---|---|---|---|---|---|---|---|---|---|\n"
        for r in rows {
            md += "| \(model.rawValue) | \(r.pass) | \(r.sample.id) | \(r.language) | \(ms(r.firstInterim)) | \(ms(r.firstInterimTranslated)) | \(ms(r.eosToFinal)) | \(ms(r.eosToTranslated)) | \(String(format: "%.2f", r.errorRate)) | \(r.missing.isEmpty ? "—" : r.missing.joined(separator: ", ")) | \(r.missingTranslation.isEmpty ? "—" : r.missingTranslation.joined(separator: ", ")) |\n"
        }
        md += "\nTranscripts / translations:\n\n"
        for r in rows where r.pass != "auto-warm" {
            md += "- `\(model.rawValue)` \(r.pass) **\(r.sample.id)**: \(r.finalText) → \(r.translation)\n"
        }
        // Medians (warm passes only)
        let warm = rows.filter { $0.pass != "auto-cold" }
        func med(_ xs: [Double]) -> Double? { let s = xs.sorted(); return s.isEmpty ? nil : s[s.count / 2] }
        let summary = String(format: "warm medians (%@): first interim %@ ms, EOS→final %@ ms, EOS→translated %@ ms; key-term misses src %d / tr %d over %d utterances",
                             model.rawValue, ms(med(warm.compactMap(\.firstInterim))), ms(med(warm.compactMap(\.eosToFinal))),
                             ms(med(warm.compactMap(\.eosToTranslated))), warm.reduce(0) { $0 + $1.missing.count },
                             warm.reduce(0) { $0 + $1.missingTranslation.count }, warm.count)
        print(summary)
        md += "\n" + summary + "\n"
        if let out { try md.write(to: out, atomically: true, encoding: .utf8); print("wrote", out.path) }
    }

    // MARK: long

    static func long(model: LocalModel, dir: URL) async throws {
        _ = try await LocalBench.load(model)
        for (sample, fixed) in [(Samples.longEnglish, false), (Samples.longKorean, false)] {
            let rec = LocalRecognizer()
            let recorder = Recorder(translate: false)
            try await rec.start(model: model, language: fixed ? sample.language : nil) { recorder.record($0) }
            var noise = Samples.Noise(seed: 7)
            let speech = try Samples.read(try Samples.synthesize(sample, into: dir))
            let audio = withNoise(speech, lead: 0.8, tail: 1.5, noise: &noise)
            let t0 = now()
            _ = await paced(rec, audio: audio, noise: &noise)
            await rec.stop()
            let ev = recorder.events.withLock { $0 }
            let finals = ev.filter { $0.update.isFinal && !$0.update.source.isEmpty }
            let text = finals.map(\.update.source).joined(separator: " ")
            let ids = Set(ev.map(\.update.id))
            let finalIds = Set(ev.filter(\.update.isFinal).map(\.update.id))
            let stats = await rec.currentStats
            print("== \(sample.id) [\(model.rawValue)] audio \(String(format: "%.1f", Double(speech.count) / 16000)) s, wall \(String(format: "%.1f", now() - t0)) s")
            let finalsPerID = Dictionary(grouping: ev.filter(\.update.isFinal), by: \.update.id).mapValues(\.count)
            print("external ids \(ids.count), finals \(finals.count), every id has exactly one final: \(ids == finalIds && finalsPerID.values.allSatisfy { $0 == 1 }), window decodes \(stats.windowDecodes), deduped words \(stats.dedupedWords), partials \(stats.partialDecodes), aborted \(stats.abortedPartials), dropped \(stats.droppedWindows)")
            print("partial updates before final: \(ev.filter { !$0.update.isFinal }.count), longest partial \(ev.filter { !$0.update.isFinal }.map(\.update.source.count).max() ?? 0) chars")
            for f in finals { print("  [\(f.update.language)] \(f.update.source)") }
            print(String(format: "%@ = %.3f", sample.language == "ko" ? "CER" : "WER", Score.errorRate(sample.text, text, language: sample.language)))
            print("missing:", Score.missing(text, sample.mustHave))
            print("n-grams repeated more often than in the script (duplication check):", extraRepeats(reference: sample.text, hypothesis: text))
        }
    }

    /// 3-grams that occur more often in the hypothesis than in the reference (overlap duplicated).
    static func extraRepeats(reference: String, hypothesis: String) -> [String] {
        func grams(_ s: String) -> [String: Int] {
            let w = Score.words(s)
            guard w.count >= 3 else { return [:] }
            var c: [String: Int] = [:]
            for i in 0...(w.count - 3) { c[w[i..<(i + 3)].joined(separator: " "), default: 0] += 1 }
            return c
        }
        let r = grams(reference)
        return grams(hypothesis).filter { $0.value > max(1, r[$0.key] ?? 0) }.map { "\($0.key)×\($0.value)" }.sorted()
    }

    // MARK: silence

    static func silence(model: LocalModel) async throws {
        _ = try await LocalBench.load(model)
        let rec = LocalRecognizer()
        let recorder = Recorder(translate: false)
        try await rec.start(model: model, language: nil) { recorder.record($0) }
        var noise = Samples.Noise(seed: 99)
        var audio = noise.next(20 * 16000)                       // 20 s room noise (-62 dBFS)
        audio += [Float](repeating: 0, count: 10 * 16000)         // 10 s digital silence
        var loud = Samples.Noise(seed: 5, amplitude: 0.004)       // 15 s louder fan-like noise (-53 dBFS)
        audio += loud.next(15 * 16000)
        _ = await paced(rec, audio: audio, realtime: false, noise: &noise)
        await rec.stop()
        let ev = recorder.events.withLock { $0 }
        print("silence/noise 45 s → updates: \(ev.count)", ev.map(\.update.source))
        print("stats:", await rec.currentStats, "noise floor dB:", await rec.noiseFloorDB)
    }

    // MARK: stop

    static func stopTest(model: LocalModel, dir: URL) async throws {
        _ = try await LocalBench.load(model)
        let sample = Samples.conversation[0]
        let speech = try Samples.read(try Samples.synthesize(sample, into: dir))
        let rec = LocalRecognizer()
        let recorder = Recorder(translate: false)
        try await rec.start(model: model, language: nil) { recorder.record($0) }
        var noise = Samples.Noise(seed: 3)
        let cut = Int(Double(speech.count) * 0.6)
        let audio = withNoise(Array(speech[0..<cut]), lead: 0.5, tail: 0, noise: &noise)
        _ = await paced(rec, audio: audio, noise: &noise)
        let t0 = now()
        await rec.stop()
        let stopTime = now()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let ev = recorder.events.withLock { $0 }
        let late = ev.filter { $0.t > stopTime }
        print(String(format: "stop() mid-utterance returned in %.0f ms", (stopTime - t0) * 1000))
        for e in ev { print("  \(e.update.isFinal ? "FINAL" : "partial") \(e.update.id.uuidString.prefix(8)) \(e.update.source)") }
        print("final before stop returned: \(ev.contains { $0.update.isFinal && $0.t <= stopTime }), callbacks after stop: \(late.count)")
        // push after stop is ignored; restart works and is warm
        await rec.push(noise.next(16000))
        let r0 = now()
        try await rec.start(model: model, language: "en") { recorder.record($0) }
        print(String(format: "warm restart in %.0f ms", (now() - r0) * 1000))
        await rec.stop()
    }

    // MARK: quit while listening

    /// Calls exit(0) while a whisper decode is running on the GPU (app Quit mid-sentence).
    /// Must exit with status 0 (no ggml SIGABRT).
    static func quitWhileListening(model: LocalModel, dir: URL) async throws {
        _ = try await LocalBench.load(model)
        let rec = LocalRecognizer()
        let recorder = Recorder(translate: false)
        try await rec.start(model: model, language: nil) { recorder.record($0) }
        var noise = Samples.Noise(seed: 11)
        let speech = try Samples.read(try Samples.synthesize(Samples.longEnglish, into: dir))
        let audio = withNoise(Array(speech.prefix(16000 * 3)), lead: 0.3, tail: 0, noise: &noise)
        _ = await paced(rec, audio: audio, noise: &noise)
        print("partials so far:", recorder.events.withLock { $0.count }, "— calling exit(0) while listening")
        exit(0)
    }

    // MARK: short replies

    /// Short replies decoded exactly as the streaming final sees them (0.4 s noisy pre-roll +
    /// speech + 0.25 s post-roll), in auto, fixed-ko and fixed-en modes.
    static func short(model: LocalModel, dir: URL) async throws {
        _ = try await LocalBench.load(model)
        let items: [(String, String, String)] = [
            ("네.", "Yuna", "ko"), ("예.", "Yuna", "ko"), ("응.", "Yuna", "ko"), ("아니요.", "Yuna", "ko"),
            ("좋아요.", "Yuna", "ko"), ("맞아요.", "Yuna", "ko"), ("네네.", "Yuna", "ko"), ("네 개요.", "Yuna", "ko"),
            ("Yes.", "Samantha", "en"), ("No.", "Samantha", "en"), ("Okay.", "Samantha", "en"), ("Sure.", "Samantha", "en"),
            ("Fifteen.", "Samantha", "en"), ("Thanks.", "Samantha", "en"),
        ]
        var ok = [String: Int]()
        for (i, (text, voice, lang)) in items.enumerated() {
            let s = Sample(id: "short-\(i)", voice: voice, language: lang, text: text, mustHave: [], translationMustHave: [])
            let speech = try Samples.read(try Samples.synthesize(s, into: dir))
            let b = Samples.speechBounds(speech)
            var noise = Samples.Noise(seed: UInt64(100 + i))
            let core = Array(speech[b.start..<b.end])
            let window = withNoise(core, lead: 0.4, tail: 0.25, noise: &noise)
            var line = String(format: "%@ (%.2fs)", text, Double(core.count) / 16000)
            for mode in [nil, "ko", "en"] as [String?] {
                guard let r = try await LocalBench.transcribe(model, samples: window, language: mode) else { continue }
                let t = r.text.trimmingCharacters(in: .whitespaces)
                let good = r.language == lang && Score.norm(t).trimmingCharacters(in: .punctuationCharacters) == Score.norm(text).trimmingCharacters(in: .punctuationCharacters)
                ok[mode ?? "auto", default: 0] += good ? 1 : 0
                line += "  | \(mode ?? "auto"): [\(r.language)] \(t) \(good ? "✓" : "✗") \(String(format: "%.0fms", (r.decode + r.detect) * 1000))"
            }
            print(line)
        }
        print("correct (exact text + language) of \(items.count):", ok)
    }

    /// Robustness of isolated short replies to the noise realization (20 seeds each).
    static func neVariance(model: LocalModel, dir: URL) async throws {
        _ = try await LocalBench.load(model)
        for (text, voice) in [("네.", "Yuna"), ("네네.", "Yuna"), ("Yes.", "Samantha")] {
            let s = Sample(id: "ne-\(text)", voice: voice, language: voice == "Yuna" ? "ko" : "en", text: text, mustHave: [], translationMustHave: [])
            let speech = try Samples.read(try Samples.synthesize(s, into: dir))
            let b = Samples.speechBounds(speech)
            let core = Array(speech[b.start..<b.end])
            var counts: [String: [String: Int]] = [:]
            for seed in 1...20 {
                var noise = Samples.Noise(seed: UInt64(seed * 7919))
                let window = withNoise(core, lead: 0.4, tail: 0.25, noise: &noise)
                for mode in [nil, s.language] as [String?] {
                    guard let r = try await LocalBench.transcribe(model, samples: window, language: mode) else { continue }
                    counts[mode ?? "auto", default: [:]]["[\(r.language)] \(r.text.trimmingCharacters(in: .whitespaces))", default: 0] += 1
                }
            }
            print(text, counts.map { "\($0.key): \($0.value.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: ", "))" }.sorted().joined(separator: "  ||  "))
        }
    }

    // MARK: rtf

    static func rtf(model: LocalModel, dir: URL) async throws {
        await LocalBench.unload()
        let t0 = now()
        let info = try await LocalBench.load(model)
        print(String(format: "%@: load %.2f s (cold process)", model.rawValue, now() - t0), info.device)
        for pass in ["cold", "warm"] {
            for sample in Samples.conversation {
                let audio = try Samples.read(try Samples.synthesize(sample, into: dir))
                let t = now()
                guard let r = try await LocalBench.transcribe(model, samples: audio, language: nil) else { continue }
                let wall = now() - t
                let dur = Double(audio.count) / 16000
                print(String(format: "%@ %@ %@ audio %.2fs detect %.0fms decode %.0fms wall %.0fms RTF %.3f lang=%@ | %@",
                             model.rawValue, pass, sample.id, dur, r.detect * 1000, r.decode * 1000, wall * 1000, wall / dur, r.language,
                             r.text.trimmingCharacters(in: .whitespaces)))
            }
        }
    }

    // MARK: translate

    static func translate() async throws {
        print("installed en→ko \(await MacTranslator.installed(from: "en", to: "ko")) [\(await MacTranslator.strategyName(from: "en", to: "ko") ?? "none")], ko→en \(await MacTranslator.installed(from: "ko", to: "en")) [\(await MacTranslator.strategyName(from: "ko", to: "en") ?? "none")]")
        let cases: [(String, String, String)] = [
            ("네", "ko", "en"), ("네.", "ko", "en"), ("예.", "ko", "en"), ("응", "ko", "en"), ("네네", "ko", "en"), ("네?", "ko", "en"),
            ("네, 맞아요.", "ko", "en"), ("오전 10시에 만나요.", "ko", "en"), ("오전에만 가능해요.", "ko", "en"),
            ("아니요.", "ko", "en"), ("네, 3월 15일 목요일 오전 10시에 마루 데모 가능합니다.", "ko", "en"),
            ("네 개만 보내 주세요.", "ko", "en"), ("아직 열다섯 개는 보내지 마세요. 오리온 검토 후에 쉰 개만 필요해요.", "ko", "en"),
            ("아직 15개는 보내지 마세요. 오리온 검토 후에 50개만 필요해요.", "ko", "en"),
            ("Yes.", "en", "ko"), ("Please don't ship fifteen units yet.", "en", "ko"),
            ("Please ask Daniel Kim if we should hold 15 Navara units until Thursday. Do not send them today.", "en", "ko"),
            ("Hi Yuna, can we move the Maru demo to Thursday, March 15th at 10am?", "en", "ko"),
            ("목요일 오전에는 내게만 보내주세요. 금요일에는 보내지 마세요.", "ko", "en"),
        ]
        for (text, from, to) in cases {
            let t = now()
            let r = try await MacTranslator.translate(text, from: from, to: to)
            print(String(format: "%@→%@ %5.0f ms  %@ → %@", from, to, (now() - t) * 1000, text, r))
        }
    }
}
