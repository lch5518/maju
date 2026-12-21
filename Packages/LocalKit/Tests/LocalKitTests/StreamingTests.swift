import Foundation
import Synchronization
import Testing
@testable import LocalKit

@Suite("Segmenter / VAD")
struct SegmenterTests {
    @Test func preRollEndpointAndStableID() {
        let vocab = ["hello", "world"]
        var seed: UInt64 = 1
        var audio = WordAudio.noise(16000, seed: &seed)                       // 1 s room noise
        audio += WordAudio.render(["hello", "world"], vocabulary: vocab, seed: &seed)
        audio += WordAudio.noise(16000 * 2, seed: &seed)                      // 2 s silence → endpoint
        var seg = Segmenter()
        var events: [SegmenterEvent] = []
        for i in stride(from: 0, to: audio.count, by: 1600) {
            events += seg.push(Array(audio[i..<min(audio.count, i + 1600)]))
        }
        var started: [UUID] = [], partialIDs: Set<UUID> = [], finals: [Utterance] = []
        for e in events {
            switch e {
            case .started(let id, _): started.append(id)
            case .partial(let id, _, _, _): partialIDs.insert(id)
            case .final(let u): finals.append(u)
            case .discarded: Issue.record("unexpected discard")
            }
        }
        #expect(started.count == 1)
        #expect(finals.count == 1)
        #expect(partialIDs == [started[0]])
        let u = finals[0]
        #expect(u.id == started[0] && u.reason == .endpoint)
        // Pre-roll: utterance starts ≈ 400 ms before the first word (which starts at 1.0 s).
        #expect(abs(Double(u.startSample) / 16000 - 0.6) < 0.08)
        // Both words are inside; trailing silence trimmed to the 250 ms post-roll.
        #expect(WordAudio.decode(u.samples, vocabulary: vocab) == ["hello", "world"])
        let speechEnd = 1.0 + 2 * Double(WordAudio.wordSamples + WordAudio.gapSamples) / 16000
        #expect(Double(u.startSample + u.samples.count) / 16000 < speechEnd + 0.4)
    }

    @Test func shortClickIsDiscardedAndSilenceIsQuiet() {
        var seed: UInt64 = 2
        var seg = Segmenter()
        var events = seg.push(WordAudio.noise(16000 * 5, seed: &seed))
        #expect(events.isEmpty)
        var click = WordAudio.noise(16000, seed: &seed)
        for i in 8000..<9600 { click[i] = 0.3 * sin(Float(i)) }            // 100 ms burst
        events = seg.push(click + WordAudio.noise(16000 * 2, seed: &seed))
        #expect(events.contains { if case .discarded = $0 { return true } else { return false } })
        #expect(!events.contains { if case .final = $0 { return true } else { return false } })
    }

    @Test func steadyFanNoiseIsRejectedAndSpeechOverItStillDetected() {
        let vocab = ["over", "the", "fan"]
        var seed: UInt64 = 13
        var seg = Segmenter()
        var events = seg.push([Float](repeating: 0, count: 16000 * 2))          // digital silence: floor → -90
        // A fan starts: ≈ -49 dBFS steady noise for 6 s, well above the -55 dBFS absolute floor.
        let fan = { (n: Int, seed: inout UInt64) in WordAudio.noise(n, seed: &seed, amplitude: 0.006) }
        events += seg.push(fan(16000 * 6, &seed))
        #expect(!events.contains { if case .final = $0 { return true } else { return false } })
        #expect(seg.noiseFloorDB > -55)
        // Speech over the fan is still detected and endpointed once the speech stops.
        let speech = WordAudio.render(vocab + vocab, vocabulary: vocab, seed: &seed)
        let mixed = zip(speech, fan(speech.count, &seed)).map { $0 + $1 }
        events = seg.push(mixed + fan(16000 * 3, &seed))
        let finals = events.compactMap { e -> Utterance? in if case .final(let u) = e { return u } else { return nil } }
        #expect(finals.count == 1)
        #expect(finals.first.map { WordAudio.decode($0.samples, vocabulary: vocab) } == vocab + vocab)
    }

    @Test func longSpeechSplitsIntoOverlappingWindows() {
        let words = (0..<60).map { "w\($0 % 20)" }
        let vocab = WordAudio.vocabulary(for: [words])
        var seed: UInt64 = 3
        let audio = WordAudio.render(words, vocabulary: vocab, seed: &seed) + WordAudio.noise(16000 * 2, seed: &seed)
        var cfg = SegmenterConfig()
        cfg.maxUtteranceSeconds = 6
        cfg.splitSearchSeconds = 2
        var seg = Segmenter(config: cfg)
        var finals: [Utterance] = []
        var starts: [(UUID, UUID?)] = []
        for i in stride(from: 0, to: audio.count, by: 1600) {
            for e in seg.push(Array(audio[i..<min(audio.count, i + 1600)])) {
                if case .final(let u) = e { finals.append(u) }
                if case .started(let id, let c) = e { starts.append((id, c)) }
            }
        }
        #expect(finals.count >= 3)
        for (a, b) in zip(finals, finals.dropFirst()) {
            #expect(b.continuationOf == a.id)
            #expect(b.overlapSamples == 16000)
            // Overlap: the next window starts 1 s before the previous one ended.
            #expect(b.startSample == a.startSample + a.samples.count - 16000)
            #expect(a.samples.count <= 16000 * 6)
        }
        #expect(finals.last?.reason == .endpoint)
        #expect(finals.dropLast().allSatisfy { $0.reason == .split })
    }

    @Test func softEndpointClosesLongTurnOnBriefPauseWithoutChoppingShortTurn() {
        let part1 = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot"]         // ~2.4 s (< 5.5 s)
        let part2 = ["golf", "hotel", "india", "juliet", "kilo", "lima", "mike", "november", "oscar", "papa"] // +4.0 s → ~6.8 s total (>= 5.5 s)
        let part3 = ["quebec", "romeo", "sierra", "tango"]                            // ~1.6 s
        let vocab = WordAudio.vocabulary(for: [part1 + part2 + part3])
        var seed: UInt64 = 19
        var audio = WordAudio.noise(8_000, seed: &seed)
        audio += WordAudio.render(part1, vocabulary: vocab, seed: &seed)
        audio += WordAudio.noise(7_200, seed: &seed)                                  // 450 ms pause while short → must NOT break
        audio += WordAudio.render(part2, vocabulary: vocab, seed: &seed)
        audio += WordAudio.noise(7_200, seed: &seed)                                  // 450 ms pause after > 5.5 s → MUST close cleanly
        audio += WordAudio.render(part3, vocabulary: vocab, seed: &seed)
        audio += WordAudio.noise(24_000, seed: &seed)                                 // 1.5 s trailing silence

        var cfg = SegmenterConfig()
        cfg.softEndpointAfterSeconds = 5.5
        cfg.softEndpointSilenceSeconds = 0.36
        var seg = Segmenter(config: cfg)
        var finals: [Utterance] = []
        for i in stride(from: 0, to: audio.count, by: 1600) {
            for e in seg.push(Array(audio[i..<min(audio.count, i + 1600)])) {
                if case .final(let u) = e { finals.append(u) }
            }
        }
        #expect(finals.count == 2, "expected 2 turns (not chopped at 2.4 s, closed at 6.8 s), got \(finals.count)")
        #expect(finals.allSatisfy { $0.reason == .endpoint })
        if finals.count == 2 {
            #expect(WordAudio.decode(finals[0].samples, vocabulary: vocab) == part1 + part2)
            #expect(WordAudio.decode(finals[1].samples, vocabulary: vocab) == part3)
        }
    }
}

@Suite("LocalRecognizer streaming (fake back end)")
struct RecognizerTests {
    @Test func stableIDPartialsThenExactlyOneFinal() async throws {
        let words = ["hi", "yuna", "can", "we", "move", "the", "demo"]
        let vocab = WordAudio.vocabulary(for: [words])
        let fake = FakeTranscriber(vocabulary: vocab)
        let rec = LocalRecognizer(transcriber: fake)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: "en") { log.record($0) }
        var seed: UInt64 = 4
        await rec.feed(WordAudio.noise(8000, seed: &seed) + WordAudio.render(words, vocabulary: vocab, seed: &seed)
                       + WordAudio.noise(16000 * 2, seed: &seed), yieldEvery: 1)
        await rec.stop()
        let ups = log.all
        #expect(Set(ups.map(\.id)).count == 1)
        #expect(ups.filter(\.isFinal).count == 1)
        #expect(ups.last?.isFinal == true)
        #expect(ups.last?.source == words.joined(separator: " "))
        #expect(ups.allSatisfy { $0.language == "en" })
        #expect(fake.calls.withLock { $0.allSatisfy { $0.language == "en" } })
    }

    @Test func repeatedNaturalPhrasesAcrossUtterancesAreKept() async throws {
        let vocab = ["yes", "thank", "you"]
        let fake = FakeTranscriber(vocabulary: vocab)
        let rec = LocalRecognizer(transcriber: fake)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: nil) { log.record($0) }
        var seed: UInt64 = 5
        var audio: [Float] = []
        for phrase in [["yes"], ["yes"], ["thank", "you", "thank", "you"], ["thank", "you"]] {
            audio += WordAudio.render(phrase, vocabulary: vocab, seed: &seed) + WordAudio.noise(16000 * 2, seed: &seed)
        }
        await rec.feed(audio)
        await rec.stop()
        let finals = log.finals.map(\.source)
        #expect(finals == ["yes", "yes", "thank you thank you", "thank you"])
        #expect(Set(log.finals.map(\.id)).count == 4)
    }

    @Test(arguments: [8_000, 9_100, 10_300, 11_700, 12_900, 14_100, 15_500])
    func forcedSplitKeepsOneExternalUtteranceWithDedupAndNaturalRepetition(leadIn: Int) async throws {
        // ~30 s of continuous speech (no 0.8 s pause) with natural repetitions scattered through
        // it, split by 6 s sliding windows with 1 s overlap into several internal windows.
        var script: [String] = []
        let filler = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet",
                      "kilo", "lima", "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango"]
        let repeats: [[String]] = [["thank", "you", "thank", "you"], ["no", "no", "no"], ["yes", "yes"],
                                   ["very", "very", "good"], ["again", "again"]]
        for i in 0..<16 {
            script += Array(filler[(i * 3) % filler.count..<min(filler.count, (i * 3) % filler.count + 3)])
            script += repeats[i % repeats.count]
        }
        let vocab = WordAudio.vocabulary(for: [script])
        let fake = FakeTranscriber(vocabulary: vocab)
        let rec = LocalRecognizer(transcriber: fake, config: testConfig())
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: "en") { log.record($0) }
        var seed: UInt64 = 6
        let audio = WordAudio.noise(leadIn, seed: &seed) + WordAudio.render(script, vocabulary: vocab, seed: &seed)
            + WordAudio.noise(16000 * 2, seed: &seed)
        #expect(Double(audio.count) / 16000 > 25)
        await rec.feed(audio)
        await rec.stop()
        let stats = await rec.currentStats
        let ups = log.all
        #expect(stats.windowDecodes >= 4, "expected several internal windows, got \(stats.windowDecodes)")
        #expect(stats.dedupedWords > 0)
        #expect(Set(ups.map(\.id)).count == 1, "one external id for the uninterrupted utterance")
        #expect(ups.filter(\.isFinal).count == 1, "one external final")
        #expect(ups.last?.isFinal == true)
        let got = (ups.last?.source ?? "").split(separator: " ").map(String.init)
        let firstDiff = (0..<min(got.count, script.count)).first { got[$0] != script[$0] } ?? min(got.count, script.count)
        #expect(got == script, "lead-in \(leadIn): diverges at word \(firstDiff): got …\(got[max(0, firstDiff - 4)..<min(got.count, firstDiff + 6)].joined(separator: " ")) expected …\(script[max(0, firstDiff - 4)..<min(script.count, firstDiff + 6)].joined(separator: " "))")
        // Partials are cumulative: each one is a prefix-consistent growth of the caption.
        let partials = ups.filter { !$0.isFinal }.map(\.source)
        #expect(partials.count > 5)
        #expect(partials.last.map { (ups.last?.source ?? "").hasPrefix(String($0.prefix(40))) } == true)
    }

    @Test func silenceProducesNothing() async throws {
        let fake = FakeTranscriber(vocabulary: ["x"])
        let rec = LocalRecognizer(transcriber: fake)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: nil) { log.record($0) }
        var seed: UInt64 = 7
        await rec.feed(WordAudio.noise(16000 * 30, seed: &seed) + [Float](repeating: 0, count: 16000 * 5))
        await rec.stop()
        #expect(log.all.isEmpty)
        #expect(fake.calls.withLock { $0.isEmpty })
    }

    @Test func stopMidUtteranceDeliversFinalBeforeReturningAndNothingAfter() async throws {
        let words = ["please", "do", "not", "ship", "fifteen", "units"]
        let vocab = WordAudio.vocabulary(for: [words])
        let fake = FakeTranscriber(vocabulary: vocab, delay: 0.05)
        let rec = LocalRecognizer(transcriber: fake)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: "en") { log.record($0) }
        var seed: UInt64 = 8
        await rec.feed(WordAudio.render(words, vocabulary: vocab, seed: &seed))   // no trailing silence
        await rec.stop()
        let atStop = log.all
        #expect(atStop.filter(\.isFinal).count == 1)
        #expect(atStop.last?.source == words.joined(separator: " "))
        await rec.push(WordAudio.render(words, vocabulary: vocab, seed: &seed))   // ignored after stop
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(log.all.count == atStop.count)
        // Restart works.
        try await rec.start(model: .turbo, language: "en") { log.record($0) }
        await rec.stop()
    }

    @Test func backlogIsBoundedAndEveryCaptionStillCloses() async throws {
        let vocab = ["one", "two", "three"]
        let fake = FakeTranscriber(vocabulary: vocab, delay: 0.6)           // decoder far slower than real time
        var cfg = LocalRecognizer.Config()
        cfg.maxPendingFinalSeconds = 6
        let rec = LocalRecognizer(transcriber: fake, config: cfg)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: "en") { log.record($0) }
        var seed: UInt64 = 9
        var audio: [Float] = []
        for _ in 0..<12 {
            audio += WordAudio.render(["one", "two", "three", "one", "two"], vocabulary: vocab, seed: &seed)
            audio += WordAudio.noise(16000, seed: &seed)
        }
        await rec.feed(audio, yieldEvery: 1000)                              // push burst, no waiting
        await rec.stop()
        let stats = await rec.currentStats
        #expect(stats.droppedWindows > 0)
        #expect(stats.windowDecodes < 12)
        let ids = Set(log.all.map(\.id))
        let finalsPerID = Dictionary(grouping: log.finals, by: \.id).mapValues(\.count)
        #expect(ids.allSatisfy { finalsPerID[$0] == 1 }, "every caption row that was shown gets exactly one final")
    }

    @Test func nonSpeechAfterPartialIsRetractedWithEmptyFinal() async throws {
        let vocab = ["uh", "hmm"]
        // Partials decode to text; the final decode is a credit hallucination → retract.
        let fake = FakeTranscriber(vocabulary: vocab, output: { words in words.count >= 4 ? "시청해주셔서 감사합니다" : words.joined(separator: " ") })
        let rec = LocalRecognizer(transcriber: fake)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: "ko") { log.record($0) }
        var seed: UInt64 = 10
        await rec.feed(WordAudio.render(["uh", "hmm", "uh", "hmm"], vocabulary: vocab, seed: &seed) + WordAudio.noise(16000 * 2, seed: &seed),
                       pace: 0.03)
        await rec.stop()
        let ups = log.all
        #expect(ups.contains { !$0.isFinal })
        #expect(ups.last?.isFinal == true && ups.last?.source == "")
        #expect(ups.filter(\.isFinal).count == 1)
    }

    @Test func autoModePassesNilAndFixedModePassesLanguage() async throws {
        let vocab = ["a", "b", "c", "d"]
        let fake = FakeTranscriber(vocabulary: vocab, language: "ko")
        let rec = LocalRecognizer(transcriber: fake)
        let log = UpdateLog()
        try await rec.start(model: .turbo, language: nil) { log.record($0) }
        var seed: UInt64 = 12
        await rec.feed(WordAudio.render(vocab, vocabulary: vocab, seed: &seed) + WordAudio.noise(16000 * 2, seed: &seed))
        await log.waitForFinals(1)
        await rec.setLanguage("en")
        await rec.feed(WordAudio.render(vocab, vocabulary: vocab, seed: &seed) + WordAudio.noise(16000 * 2, seed: &seed))
        await rec.stop()
        let calls = fake.calls.withLock { $0 }
        #expect(calls.first?.language == nil)
        #expect(calls.last?.language == "en")
        #expect(log.finals.map(\.language) == ["ko", "en"])
        await #expect(throws: LocalKitError.unsupportedLanguage("zz")) {
            try await rec.start(model: .turbo, language: "zz") { _ in }
        }
        // Cohere supports 13 Apple-Translation languages (not Russian); Whisper supports all 25.
        await #expect(throws: LocalKitError.unsupportedLanguage("ru")) {
            try await rec.start(model: .cohereNano, language: "ru", pair: ("ru", "en")) { _ in }
        }
        try await rec.start(model: .turbo, language: "ru", pair: ("ru", "ko")) { _ in }
        await rec.stop()
    }

    @Test func conversationalModeRotatesNonstopSpeechWithoutDroppingWords() async throws {
        // ~20 s of uninterrupted speech with zero pauses in conversational mode: must auto-break
        // into multiple concise finalized rows without losing or duplicating words.
        let filler = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet",
                      "kilo", "lima", "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango"]
        let script = (0..<50).map { filler[$0 % filler.count] }
        let vocab = WordAudio.vocabulary(for: [script])
        let fake = FakeTranscriber(vocabulary: vocab)
        let rec = LocalRecognizer(transcriber: fake, config: .conversational)
        let log = UpdateLog()
        try await rec.start(model: .cohereNano, language: "en") { log.record($0) }
        var seed: UInt64 = 21
        let audio = WordAudio.noise(8_000, seed: &seed) + WordAudio.render(script, vocabulary: vocab, seed: &seed)
            + WordAudio.noise(16_000 * 2, seed: &seed)
        await rec.feed(audio)
        await rec.stop()
        let finals = log.finals
        #expect(finals.count >= 2, "expected nonstop speech to rotate into multiple turns, got \(finals.count)")
        #expect(Set(finals.map(\.id)).count == finals.count)
        let combined = finals.map(\.source).joined(separator: " ").split(separator: " ").map(String.init)
        #expect(combined == script)
    }

    @Test func earlyTextLengthBreakRotatesLongRapidCaption() async throws {
        // ~8 s continuous speech (< 10 s maxUtteranceSeconds) whose partial already produces a long
        // sentence (> 110 chars) at 4.5 s → conversational mode splits early into >= 2 rows.
        let words = (0..<22).map { "w\($0)" }
        let vocab = WordAudio.vocabulary(for: [words])
        let fake = FakeTranscriber(vocabulary: vocab, output: { decoded in
            decoded.map { "longword_\($0)_text" }.joined(separator: " ") + "."
        })
        let rec = LocalRecognizer(transcriber: fake, config: .conversational)
        let log = UpdateLog()
        try await rec.start(model: .cohereNano, language: "en") { log.record($0) }
        var seed: UInt64 = 29
        let audio = WordAudio.noise(8_000, seed: &seed) + WordAudio.render(words, vocabulary: vocab, seed: &seed)
            + WordAudio.noise(16_000 * 2, seed: &seed)
        await rec.feed(audio, pace: 0.015)
        await rec.stop()
        #expect(log.finals.count >= 2, "expected early character-limit break before 10 s, got \(log.finals.count)")
    }

    @Test func autoModeNeverLocksCohereAndSplitsOnLanguageSwitch() async throws {
        // Speaker A speaks Korean first, then Speaker B immediately speaks English with zero pause.
        // Cohere auto mode must keep passing language == nil and split cleanly into ko then en rows.
        let koWords = (0..<20).map { "ko\($0)" }
        let enWords = (0..<20).map { "en\($0)" }
        let vocab = WordAudio.vocabulary(for: [koWords + enWords])
        final class BilingualTranscriber: SpeechTranscriber, @unchecked Sendable {
            let vocab: [String]
            let languagesSeen = Mutex<[String?]>([])
            init(vocab: [String]) { self.vocab = vocab }
            func transcribe(_ samples: [Float], language: String?, partial: Bool, abort: AbortFlag?) async throws -> TranscriptResult? {
                languagesSeen.withLock { $0.append(language) }
                let decoded = WordAudio.decode(samples, vocabulary: vocab)
                let enCount = decoded.filter { $0.hasPrefix("en") }.count
                let koCount = decoded.filter { $0.hasPrefix("ko") }.count
                let lang = enCount > koCount ? "en" : "ko"
                let text = decoded.joined(separator: " ")
                return TranscriptResult(text: text, language: lang, detectionTrusted: true)
            }
        }
        let back = BilingualTranscriber(vocab: vocab)
        // Even in continuous mode (120 s cap), a language change on a split window must close the ko row and start an en row.
        var cfg = LocalRecognizer.Config()
        cfg.segmenter.maxUtteranceSeconds = 6
        cfg.segmenter.splitSearchSeconds = 2
        let rec = LocalRecognizer(transcriber: back, config: cfg)
        let log = UpdateLog()
        try await rec.start(model: .cohereNano, language: nil) { log.record($0) }
        var seed: UInt64 = 33
        let audio = WordAudio.noise(8_000, seed: &seed)
            + WordAudio.render(koWords + enWords, vocabulary: vocab, seed: &seed)
            + WordAudio.noise(16_000 * 2, seed: &seed)
        await rec.feed(audio)
        await rec.stop()
        #expect(back.languagesSeen.withLock { $0.allSatisfy { $0 == nil } }, "Cohere auto mode must never lock language")
        let langs = log.finals.map(\.language)
        #expect(langs.contains("ko") && langs.contains("en"), "expected both ko and en turns, got \(langs)")
        #expect(langs.first == "ko" && langs.last == "en", "expected ko then en order, got \(langs)")
    }
}
