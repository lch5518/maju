import AVFoundation
import Foundation
import GeminiBridge
import LocalKit
import MajuCore
import MajuEngines
import Synchronization
import Testing

// 실제 구성 요소 테스트
// - MacTranslator(Apple 번역, 기기 내): 언어 팩이 설치되어 있으면 실행
// - LocalRecognizer(Whisper large-v3-turbo, Metal): MAJU_REAL_LOCAL=1 이고 모델이 설치되어 있으면 실행
// - LocalRecognizer(Cohere Transcribe 2.0 Nano / 2B, Core ML): MAJU_REAL_LOCAL=1 이고 그 모델이 설치되어 있으면 실행
//   음성은 AVSpeechSynthesizer 로 메모리에서만 합성합니다 (파일을 만들지 않음).

enum RealEnv {
    static var local: Bool {
        ProcessInfo.processInfo.environment["MAJU_REAL_LOCAL"] == "1" && LocalModels.installed(.turbo)
    }

    /// 실제 Cohere: MAJU_REAL_LOCAL=1 이고 그 모델이 설치되어 있으면.
    static func cohere(_ m: LocalModel) -> Bool {
        ProcessInfo.processInfo.environment["MAJU_REAL_LOCAL"] == "1" && LocalModels.installed(m)
    }
    static var anyCohere: Bool { cohere(.cohereNano) || cohere(.cohere2B) }
    static var cohereModels: [LocalModel] { [.cohereNano, .cohere2B].filter(cohere) }

    static var translatorInstalled: Bool {
        let box = Mutex(false)
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let a = await MacTranslator.installed(from: "en", to: "ko")
            let b = await MacTranslator.installed(from: "ko", to: "en")
            box.withLock { $0 = a && b }
            sem.signal()
        }
        sem.wait()
        return box.withLock { $0 }
    }
}

/// 메모리 내 음성 합성 → 16 kHz 모노 Float32.
enum Speech {
    private final class Collector: @unchecked Sendable {
        let lock = NSLock()
        var samples: [Float] = []
        var converter: AVAudioConverter?
        var done = false
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            if converter == nil { converter = AVAudioConverter(from: buffer.format, to: target) }
            guard let converter else { return }
            let cap = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate + 64)
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
            var fed = false
            var err: NSError?
            _ = converter.convert(to: out, error: &err) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if let p = out.floatChannelData?[0] {
                samples.append(contentsOf: UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
            }
        }
    }

    static func synthesize(_ text: String, language: String) async throws -> [Float] {
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        let collector = Collector()
        let result: [Float] = await withCheckedContinuation { (c: CheckedContinuation<[Float], Never>) in
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    let finish = collector.lock.withLock { () -> Bool in
                        defer { collector.done = true }
                        return !collector.done
                    }
                    if finish { c.resume(returning: collector.lock.withLock { collector.samples }) }
                    return
                }
                collector.append(pcm)
            }
        }
        withExtendedLifetime(synth) {}
        return result
    }
}

/// 미리 합성한 음성을 실시간보다 빠르게(4배속) 100 ms 조각으로 흘려보내는 입력.
@MainActor
final class SpeechFeed: AudioInput {
    private var feeder: Task<Void, Never>?
    let samples: [Float]

    init(samples: [Float]) { self.samples = samples }

    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> {
        let (stream, c) = AsyncStream<AudioChunk>.makeStream()
        let samples = self.samples
        feeder = Task.detached {
            var i = 0
            while i < samples.count, !Task.isCancelled {
                let end = min(samples.count, i + 1_600)
                c.yield(AudioChunk(samples: Array(samples[i..<end])))
                i = end
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        return stream
    }

    func stop() { feeder?.cancel() }
}

@Suite("실제 로컬 구성 요소", .serialized)
@MainActor
struct RealLocalTests {
    @Test("Apple 번역(MacTranslator) 영↔한 실제 번역", .enabled(if: RealEnv.translatorInstalled))
    func realTranslation() async throws {
        let ko = try await MacTranslator.translate("Good morning, nice to meet you.", from: "en", to: "ko")
        #expect(Lang.containsHangul(ko))
        let en = try await MacTranslator.translate("오늘 회의를 시작하겠습니다.", from: "ko", to: "en")
        #expect(!Lang.containsHangul(en) && !en.isEmpty)
    }

    @Test("② 교정: 실제 Apple 재번역 + 실제 GeminiBridge(모의 서버) → 같은 자막에 원자적 적용",
          .enabled(if: RealEnv.translatorInstalled))
    func correctionWithRealRetranslation() async throws {
      try await WireHarness.run(scope: .localWithDecision, translator: MacTranslatorAdapter()) { h in
        await h.session.start()
        #expect(await h.speak(0))
        #expect(await h.speak(1))
        #expect(await eventually(.seconds(20)) { h.session.store.captions[1].correctionState == .applied })
        await h.session.stop()
        let c = h.session.store.captions[1]
        #expect(c.source == "Kubernetes 클러스터를 올렸어요")
        let record = try #require(c.corrections.first)
        #expect(record.original == "쿠버네티스" && record.replacement == "Kubernetes")
        #expect(record.translationAfter == c.translation)
        #expect(c.translation.contains("Kubernetes"))
        #expect(!Lang.containsHangul(c.translation))
        #expect(h.decisionServer.requests.count >= 1)
      }
    }

    @Test("실제 Whisper(turbo) 영어 발화 → 최종 자막 + 실제 번역", .enabled(if: RealEnv.local), .timeLimit(.minutes(3)))
    func realWhisperEnglish() async throws {
        var samples = try await Speech.synthesize("Good morning everyone. Let's start the meeting about the new cluster.", language: "en-US")
        samples += [Float](repeating: 0, count: 16_000 * 2)
        let feed = SpeechFeed(samples: samples)
        let gate = NetworkGate()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in LocalEngineAdapter(model: .turbo) },
            translator: MacTranslatorAdapter(),
            makeDecider: { nil },
            audio: feed, gate: gate)
        let session = InterpreterSession(dependencies: deps, mode: .local)
        await session.start()
        #expect(session.phase == .running, "\(session.errorMessage ?? "")")
        #expect(await eventually(.seconds(120)) {
            session.store.captions.contains { $0.isFinal && $0.isTranslationCurrent && !$0.translation.isEmpty }
        })
        await session.stop()
        let finals = session.store.captions.filter(\.isFinal)
        let text = finals.map(\.source).joined(separator: " ").lowercased()
        if ProcessInfo.processInfo.environment["MAJU_TEST_VERBOSE"] == "1" {
            print("[real-en] 최종: \(finals.map(\.source)) · 번역: \(finals.map(\.translation))")
        }
        #expect(text.contains("meeting"))
        #expect(finals.allSatisfy { $0.sourceLanguage == "en" })
        #expect(finals.contains { Lang.containsHangul($0.translation) })
        #expect(!gate.allowsAudio && !gate.allowsText)
    }

    @Test("실제 Cohere (Nano/2B) + Apple 번역, 자동 방향: 영어 질문·한국어 단독 '네'·영어 'Yes' → 줄마다 올바른 언어와 번역",
          .enabled(if: RealEnv.anyCohere && RealEnv.translatorInstalled), .timeLimit(.minutes(5)),
          arguments: RealEnv.cohereModels)
    func realCohereConversation(model: LocalModel) async throws {
        var samples: [Float] = []
        for (text, lang) in [("Can we move the demo to Thursday, March fifteenth?", "en-US"), ("네.", "ko-KR"), ("Yes.", "en-US")] {
            samples += try await Speech.synthesize(text, language: lang)
            samples += [Float](repeating: 0, count: 16_000 * 2)
        }
        let feed = SpeechFeed(samples: samples)
        let gate = NetworkGate()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in LocalEngineAdapter(model: model) }, translator: MacTranslatorAdapter(),
            makeDecider: { nil }, audio: feed, gate: gate)
        let session = InterpreterSession(dependencies: deps, mode: .local)
        await session.start()
        #expect(session.phase == .running, "\(session.errorMessage ?? "")")
        #expect(await eventually(.seconds(180)) {
            session.store.captions.filter { $0.isFinal && $0.isTranslationCurrent }.count >= 3
        })
        await session.stop()
        let finals = session.store.captions.filter(\.isFinal)
        if ProcessInfo.processInfo.environment["MAJU_TEST_VERBOSE"] == "1" {
            print("[real-cohere \(model.rawValue)] \(finals.map { "\($0.sourceLanguage): \($0.source) → \($0.translation)" })")
        }
        #expect(finals.count == 3, "\(finals.map(\.source))")
        guard finals.count == 3 else { return }
        #expect(finals[0].sourceLanguage == "en" && finals[0].source.contains("Thursday") && finals[0].translation.contains("목요일"))
        #expect(finals[1].sourceLanguage == "ko" && finals[1].source.contains("네"), "\(finals[1].source)")
        #expect(finals[1].translation.lowercased().contains("yes"))
        #expect(finals[2].sourceLanguage == "en" && finals[2].source.lowercased().contains("yes"))
        #expect(!gate.allowsAudio && !gate.allowsText)   // ① 완전 로컬: 아무것도 전송하지 않음
    }

    @Test("실제 Whisper(turbo) + Apple 번역: 긴 영어 발화의 진행형 미리보기 → 한 줄, 최종은 원문 전체 번역",
          .enabled(if: RealEnv.local && RealEnv.translatorInstalled), .timeLimit(.minutes(3)))
    func realProgressiveEnglish() async throws {
        var samples = try await Speech.synthesize(
            "Good morning everyone, thanks for joining the planning call. First, the review moved to Thursday. " +
            "Second, please do not ship the fifteen prototype units until the review is done. " +
            "After that we only need fifty, and Daniel will update the build.", language: "en-US")
        samples += [Float](repeating: 0, count: 16_000 * 2)
        let feed = SpeechFeed(samples: samples)
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in LocalEngineAdapter(model: .turbo, segmentation: .continuous) }, translator: MacTranslatorAdapter(),
            makeDecider: { nil }, audio: feed, gate: NetworkGate())
        let session = InterpreterSession(dependencies: deps, mode: .local)
        var previews: [String] = []
        await session.start()
        #expect(session.phase == .running, "\(session.errorMessage ?? "")")
        #expect(await eventually(.seconds(150)) {
            if let c = session.store.captions.last, c.isPreview, previews.last != c.translation { previews.append(c.translation) }
            return session.store.captions.contains { $0.isFinal && $0.isTranslationCurrent }
        })
        await session.stop()
        let caps = session.store.captions
        #expect(caps.count == 1, "\(caps.map(\.source))")
        let c = try #require(caps.first)
        #expect(previews.count >= 2)
        #expect(c.translationOrigin == .local && !c.isPreview)
        let direct = try await MacTranslator.translate(c.source, from: c.sourceLanguage, to: c.targetLanguage)
        #expect(c.translation == direct)
        #expect(session.translations.stats.fullCalls == 1)
        if ProcessInfo.processInfo.environment["MAJU_TEST_VERBOSE"] == "1" {
            print("[real-progressive] 미리보기 \(previews.count)번, 최종: \(c.source) → \(c.translation)")
        }
    }

    @Test("실제 Whisper(turbo) 한국어 + 사전 교정(모의 Decision) + 실제 재번역",
          .enabled(if: RealEnv.local), .timeLimit(.minutes(3)))
    func realWhisperKoreanWithCorrection() async throws {
        let server = MockDecisionServer()
        let rest = try await server.start()
        defer { server.stop() }
        // Live 칸은 닫힌 루프백 포트, Decision 은 모의 서버 (공개 엔드포인트로는 아무것도 나가지 않음)
        try await Endpoints.exclusive(live: nil, rest: rest) {

        var samples = try await Speech.synthesize("오늘 쿠버네티스 클러스터를 새로 올렸습니다.", language: "ko-KR")
        samples += [Float](repeating: 0, count: 16_000 * 2)
        let feed = SpeechFeed(samples: samples)
        let gate = NetworkGate()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in LocalEngineAdapter(model: .turbo) },
            translator: MacTranslatorAdapter(),
            makeDecider: { GeminiDecider(key: WireScript.dummyKey, gate: gate) },
            audio: feed, gate: gate)
        let session = InterpreterSession(dependencies: deps, mode: .local)
        session.setDictionary([DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스", "쿠버내티스", "쿠버네티즈"])])
        session.setDecisionEnabled(true)
        await session.start()
        #expect(session.phase == .running, "\(session.errorMessage ?? "")")
        #expect(await eventually(.seconds(120)) {
            session.store.captions.contains { $0.isFinal } && session.corrections.inFlightCount == 0
                && session.store.captions.allSatisfy { $0.correctionState != .checking && (!$0.isFinal || $0.isTranslationCurrent) }
        })
        await session.stop()
        let finals = session.store.captions.filter(\.isFinal)
        let joined = finals.map(\.source).joined(separator: " ")
        #expect(finals.allSatisfy { $0.sourceLanguage == "ko" })
        if ProcessInfo.processInfo.environment["MAJU_TEST_VERBOSE"] == "1" {
            // 합성 음성에 대한 테스트 출력만 (앱은 아무것도 기록하지 않음)
            print("[real-ko] Decision 요청 \(server.requests.count)건 · 최종: \(joined) · 번역: \(finals.map(\.translation))")
        }
        // Whisper 가 변형 표기로 받아 적었으면 교정되어야 하고, 처음부터 영문이면 요청이 없어야 함
        if server.requests.isEmpty {
            #expect(!joined.contains("쿠버네티스"))
        } else {
            #expect(joined.contains("Kubernetes"))
            #expect(finals.contains { !$0.corrections.isEmpty })
            for r in server.requests { #expect(r.json["model"] as? String == "gemini-decision-1") }
        }
        }
    }
}
