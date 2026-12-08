import Foundation
import GeminiBridge
import MaruCore
import MaruEngines
import Synchronization
import Testing

// 실제 GeminiBridge 를 통한 네 가지 범위 종단 간 테스트.
// - Live: LiveEngineAdapter → LiveInterpreter → URLSessionWebSocketTask → 127.0.0.1 모의 서버
// - Decision: GeminiDecider → WordDecision → URLSession → 127.0.0.1 모의 서버
// - 로컬 인식: 결정적 대본 엔진(주입). 실제 Whisper 경로는 RealLocalTests 참고.
// 요청 수는 모의 서버 소켓에서 받은 직렬화된 프레임/요청으로 셉니다.

@MainActor
func eventually(_ timeout: Duration = .seconds(10), _ condition: @MainActor () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// 결정적 번역기 "[ko] 원문". 선택적으로 실제 MacTranslator 를 쓰는 테스트는 따로 있습니다.
final class PrefixTranslator: TextTranslator {
    func translate(_ text: String, from: String, to: String) async throws -> String { "[\(to)] \(text)" }
}

/// 테스트가 넣는 마이크 대용: 첫 샘플에 일련번호 태그를 실은 100 ms 조각.
@MainActor
final class TaggedAudio: AudioInput {
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private(set) var tag = 0
    private(set) var stops = 0

    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> {
        let (s, c) = AsyncStream<AudioChunk>.makeStream()
        continuation = c
        return s
    }

    func stop() {
        stops += 1
        continuation?.finish()
        continuation = nil
    }

    func send(_ n: Int) {
        for _ in 0..<n {
            tag += 1
            var samples = [Float](repeating: 0, count: 1_600)
            samples[0] = Float(tag) / 1_000
            continuation?.yield(AudioChunk(samples: samples))
        }
    }
}

/// 로컬 인식 대용 (네트워크 없음): 3조각마다 한 발화, 같은 UUID 로 중간→최종.
final class ScriptedLocalEngine: SpeechEngine {
    let mode: ProcessingMode = .local
    private let script: [WireScript.Line]
    private let state = Mutex<(n: Int, tags: [Int], id: UUID, sink: (@Sendable (RecognitionUpdate) -> Void)?)>((0, [], UUID(), nil))

    init(script: [WireScript.Line]) { self.script = script }

    var tags: [Int] { state.withLock { $0.tags } }

    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        state.withLock { $0.sink = onUpdate }
    }

    func push(_ samples: [Float]) async {
        let (n, id, sink) = state.withLock { s -> (Int, UUID, (@Sendable (RecognitionUpdate) -> Void)?) in
            s.n += 1
            s.tags.append(Int((samples[0] * 1_000).rounded()))
            if s.n % 3 == 1 { s.id = UUID() }
            return (s.n, s.id, s.sink)
        }
        let i = (n - 1) / 3
        guard i < script.count, let sink else { return }
        let line = script[i]
        if n % 3 == 1 {
            sink(RecognitionUpdate(id: id, source: String(line.source.prefix(4)), language: line.language, isFinal: false))
        } else if n % 3 == 0 {
            sink(RecognitionUpdate(id: id, source: line.source, language: line.language, isFinal: true))
        }
    }

    func setLanguage(_ language: String?) async {}
    func stop() async {}
}

enum WireScript {
    struct Line: Sendable { let source: String; let language: String; let translation: String }
    static let lines: [Line] = [
        Line(source: "MARKER_PREV 회의를 시작합니다", language: "ko", translation: "MARKER_PREV Let's begin the meeting"),
        Line(source: "쿠버네티스 클러스터를 올렸어요", language: "ko", translation: "I brought up the Cubernetis cluster"),
        Line(source: "마루 팀이 쿠버네티스를 씁니다", language: "ko", translation: "The Maroo team uses Cubernetis"),
    ]
    static var live: [LiveScriptLine] {
        lines.enumerated().map { i, l in
            LiveScriptLine(afterAudioFrames: 3 * (i + 1), source: l.source, language: l.language, translation: l.translation)
        }
    }
    static let dictionary = [
        DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스"]),
        DictionaryEntry(canonical: "Maru", variants: ["마루"]),
    ]
    /// 실제 키가 아닌 테스트용 더미 값.
    static let dummyKey = "TEST-DUMMY-KEY-not-a-real-key"
}

@MainActor
final class WireHarness {
    let liveServer: MockLiveServer
    let decisionServer = MockDecisionServer()
    let gate = NetworkGate()
    let audio = TaggedAudio()
    var localEngines: [ScriptedLocalEngine] = []
    fileprivate(set) var session: InterpreterSession!

    init(liveServer: MockLiveServer = MockLiveServer(script: WireScript.live)) {
        self.liveServer = liveServer
    }

    /// 모의 서버를 띄우고, 전역 잠금 안에서 엔드포인트를 루프백으로 돌린 뒤 본문을 실행합니다.
    static func run(scope: NetworkScope, translator: TextTranslator = PrefixTranslator(),
                    liveServer: MockLiveServer = MockLiveServer(script: WireScript.live),
                    timing: TranslationScheduler.Timing = .standard,
                    configure: (WireHarness) -> Void = { _ in },
                    _ body: (WireHarness) async throws -> Void) async throws {
        let h = WireHarness(liveServer: liveServer)
        configure(h)
        let live = try await h.liveServer.start()
        let rest = try await h.decisionServer.start()
        defer {
            h.liveServer.stop()
            h.decisionServer.stop()
        }
        try await Endpoints.exclusive(live: live, rest: rest) {
            h.makeSession(scope: scope, translator: translator, timing: timing)
            try await body(h)
            if h.session.isRunning { await h.session.stop() }
        }
    }

    private func makeSession(scope: NetworkScope, translator: TextTranslator, timing: TranslationScheduler.Timing) {
        let gate = self.gate
        let deps = InterpreterSession.Dependencies(
            makeEngine: { [weak self] mode in
                switch mode {
                case .local:
                    let e = ScriptedLocalEngine(script: WireScript.lines)
                    self?.localEngines.append(e)
                    return e
                case .live:
                    return LiveEngineAdapter(key: WireScript.dummyKey, gate: gate)
                }
            },
            translator: translator,
            makeDecider: { GeminiDecider(key: WireScript.dummyKey, gate: gate) },
            audio: audio,
            gate: gate,
            translationTiming: timing)
        session = InterpreterSession(dependencies: deps, mode: scope.mode)
        session.setDictionary(WireScript.dictionary)
        if scope.decision { session.setDecisionEnabled(true) }
    }

    func finals() -> Int { session.store.captions.filter(\.isFinal).count }

    /// 발화 하나(3조각)를 보내고 최종이 될 때까지 기다립니다.
    func speak(_ utterance: Int) async -> Bool {
        audio.send(3)
        return await eventually { self.finals() >= utterance + 1 }
    }

    func settled() async -> Bool {
        await eventually {
            self.session.corrections.inFlightCount == 0
                && self.session.store.captions.allSatisfy { $0.correctionState != .checking && $0.isTranslationCurrent }
        }
    }

}

/// 엔드포인트 재정의는 프로세스 전역이므로 스위트 안에서는 직렬, 스위트 사이는 Endpoints.exclusive 잠금으로 직렬.
@Suite("실제 GeminiBridge 네트워크 경계: 네 가지 범위", .serialized)
@MainActor
struct FourModeWireTests {
    @Test("범위별 직렬화된 요청 수 (모의 서버 소켓에서 계수)", arguments: NetworkScope.allCases)
    func fourScopes(scope: NetworkScope) async throws {
      try await WireHarness.run(scope: scope) { h in
        #expect(h.session.scope == scope)

        await h.session.start()
        #expect(h.session.phase == .running, "\(h.session.errorMessage ?? "")")
        for i in 0..<3 {
            #expect(await h.speak(i), "발화 \(i) 최종 대기")
        }
        #expect(await h.settled())
        await h.session.stop()
        try? await Task.sleep(for: .milliseconds(200))

        let caps = h.session.store.captions
        #expect(caps.count == 3)
        let decisions = h.decisionServer.requests

        // 오디오 경로
        if scope.sendsAudio {
            #expect(h.liveServer.connections == 1)
            #expect(h.liveServer.count(.setup) == 1)
            #expect(h.liveServer.count(.audio) == 9)
            #expect(h.liveServer.audioTags == Array(1...9)) // 하나의 스트림, 순서 보존
            #expect(h.liveServer.count(.audioStreamEnd) == 1)
            #expect(h.liveServer.headers.first?["x-goog-api-key"] == WireScript.dummyKey)
            let setup = try #require(h.liveServer.frames.first { $0.kind == .setup })
            #expect(setup.text.contains("models/gemini-4-live"))
            #expect(!setup.text.contains(WireScript.dummyKey))
            #expect(caps[0].translation == WireScript.lines[0].translation)
        } else {
            #expect(h.liveServer.connections == 0)
            #expect(h.liveServer.frames.isEmpty)
            #expect(h.localEngines.first?.tags == Array(1...9))
        }

        // 교정 텍스트 경로
        if scope.sendsText {
            // 후보 그룹: 발화1 "쿠버네티스", 발화2 "마루"+"쿠버네티스" → 3 요청, 발화0 은 후보 없음 → 0
            #expect(decisions.count == 3)
            for r in decisions {
                #expect(r.line.hasPrefix("POST /v1beta/decisions"))
                #expect(r.headers["x-goog-api-key"] == WireScript.dummyKey)
                #expect(r.json["model"] as? String == "gemini-decision-1")
                #expect(!r.bodyText.contains("MARKER_PREV"))         // 이전 발화 제외
                #expect(!r.bodyText.contains("회의를 시작합니다"))
                #expect(!r.bodyText.contains("realtimeInput"))       // 오디오 없음
                #expect(!r.bodyText.contains(WireScript.dummyKey))
                #expect(r.body.count < 4_096)
            }
            // 교정은 같은 자막에, 일치 부분만, 로컬 재번역으로 원자적으로
            #expect(caps[1].source == "Kubernetes 클러스터를 올렸어요")
            #expect(caps[1].translation == "[en] Kubernetes 클러스터를 올렸어요")
            #expect(caps[2].source == "Maru 팀이 Kubernetes를 씁니다")
            #expect(caps[2].corrections.count == 2)
            #expect(caps[0].corrections.isEmpty)
        } else {
            #expect(decisions.isEmpty)
            #expect(caps.allSatisfy { $0.corrections.isEmpty })
        }

        // 범위 ①: 어떤 바이트도 나가지 않음
        if scope == .localOnly {
            #expect(h.liveServer.totalBytes == 0 && decisions.isEmpty)
            #expect(caps.allSatisfy { $0.translation.hasPrefix("[en] ") })
        }
      }
    }

    @Test("Live → 로컬 즉시 전환: 전환 뒤 조각은 소켓에 하나도 도착하지 않음")
    func liveToLocalAtSocket() async throws {
      try await WireHarness.run(scope: .live) { h in
        await h.session.start()
        #expect(h.session.phase == .running)
        h.audio.send(5)
        #expect(await eventually { h.liveServer.count(.audio) == 5 })
        let lastLiveTag = h.audio.tag

        await h.session.setMode(.local)
        #expect(!h.gate.allowsAudio)
        h.audio.send(6)
        #expect(await eventually { h.localEngines.first?.tags.count == 6 })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(h.liveServer.audioTags.allSatisfy { $0 <= lastLiveTag })
        #expect(h.localEngines.first?.tags == Array((lastLiveTag + 1)...(lastLiveTag + 6)))
        await h.session.stop()
      }
    }

    @Test("교정 응답 대기 중 끄기: 응답이 와도 적용 안 함, 이후 Decision 요청 0")
    func decisionOffInFlightAtSocket() async throws {
      try await WireHarness.run(scope: .localWithDecision) { h in
        h.decisionServer.hold(true)
        await h.session.start()
        #expect(await h.speak(0))
        #expect(await h.speak(1)) // 후보 있음 → 요청 1, 응답 보류
        #expect(await eventually { h.decisionServer.requests.count == 1 })
        #expect(h.session.store.captions[1].correctionState == .checking)

        h.session.setDecisionEnabled(false)
        #expect(!h.gate.allowsText)
        h.decisionServer.hold(false)
        h.decisionServer.release()
        #expect(await h.speak(2)) // 후보 2개지만 꺼져 있음
        try? await Task.sleep(for: .milliseconds(400))
        await h.session.stop()

        #expect(h.decisionServer.requests.count == 1)
        let caps = h.session.store.captions
        #expect(caps[1].source == "쿠버네티스 클러스터를 올렸어요")
        #expect(caps.allSatisfy { $0.corrections.isEmpty })
      }
    }

    @Test("Decision 기권(keep_original)·낮은 확신도 → 원문 유지")
    func abstentionKeepsOriginal() async throws {
        for body in [#"{"answers":{"word":{"type":"choice","choice":"keep_original","confidence":0.99}}}"#,
                     #"{"answers":{"word":{"type":"choice","choice":"use_01","confidence":0.2}}}"#] {
          try await WireHarness.run(scope: .localWithDecision, configure: { $0.decisionServer.answerBody = body }) { h in
            await h.session.start()
            #expect(await h.speak(0))
            #expect(await h.speak(1))
            #expect(await eventually { h.session.store.captions[1].correctionState == .kept })
            await h.session.stop()
            #expect(h.session.store.captions[1].source == "쿠버네티스 클러스터를 올렸어요")
            #expect(h.decisionServer.requests.count == 1)
          }
        }
    }

    @Test("Live 키 없음: 네트워크 접속 없이 거부")
    func liveMissingKeyNoNetwork() async throws {
        let server = MockLiveServer(script: [])
        let url = try await server.start()
        defer { server.stop() }
        try await Endpoints.exclusive(live: url, rest: nil) {
            let gate = NetworkGate()
            gate.setAudio(true)
            let adapter = LiveEngineAdapter(key: "  ", gate: gate)
            await #expect(throws: (any Error).self) {
                try await adapter.start(language: nil, onUpdate: { _ in }, onStatus: { _ in })
            }
            try? await Task.sleep(for: .milliseconds(100))
            #expect(server.connections == 0)
        }
    }
}
