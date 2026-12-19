import Foundation
import MajuCore
import Synchronization
import Testing

// MARK: - 시뮬레이션 네트워크 경계

/// 직렬화된 프레임을 기록하는 가짜 "선(wire)". 실제 GeminiBridge 경계 테스트는 MajuIntegrationTests 에 있습니다.
final class Wire: Sendable {
    enum Kind: String, Sendable { case liveSetup, liveAudio, decision }
    private let frames = Mutex<[(kind: Kind, data: Data)]>([])

    func record(_ kind: Kind, _ data: Data) { frames.withLock { $0.append((kind, data)) } }
    func count(_ kind: Kind) -> Int { frames.withLock { $0.filter { $0.kind == kind }.count } }
    var total: Int { frames.withLock { $0.count } }
    func payloads(_ kind: Kind) -> [String] {
        frames.withLock { $0.filter { $0.kind == kind }.map { String(decoding: $0.data, as: UTF8.self) } }
    }
}

@MainActor
final class FakeAudio: AudioInput {
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private(set) var starts: [String?] = []
    private(set) var stops = 0
    private var seq: Float = 0

    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> {
        starts.append(deviceUID)
        let (s, c) = AsyncStream<AudioChunk>.makeStream()
        continuation = c
        return s
    }

    func stop() {
        stops += 1
        continuation?.finish()
        continuation = nil
    }

    /// 장치 분리처럼 입력 스트림이 예기치 않게 끝남.
    func endUnexpectedly() {
        continuation?.finish()
        continuation = nil
    }

    /// 순서 확인용으로 첫 샘플에 일련번호를 넣은 100 ms 조각.
    func send(_ n: Int) {
        for _ in 0..<n {
            seq += 1
            var samples = [Float](repeating: 0.01, count: 1_600)
            samples[0] = seq
            continuation?.yield(AudioChunk(samples: samples))
        }
    }
}

/// 3번 push 마다 발화 하나: 1번째 push 에 중간, 3번째 push 에 최종 (같은 UUID).
final class ScriptedEngine: SpeechEngine {
    let mode: ProcessingMode
    private let wire: Wire
    private let gate: NetworkGate
    private let script: [String]
    private let state = Mutex<(pushes: Int, order: [Float], language: String??, onUpdate: (@Sendable (RecognitionUpdate) -> Void)?, ids: [UUID])>((0, [], nil, nil, []))
    private let statusSink = Mutex<(@Sendable (EngineStatus) -> Void)?>(nil)
    let stopped = Counter()

    init(mode: ProcessingMode, wire: Wire, gate: NetworkGate, script: [String]) {
        self.mode = mode
        self.wire = wire
        self.gate = gate
        self.script = script
    }

    var pushes: Int { state.withLock { $0.pushes } }
    var order: [Float] { state.withLock { $0.order } }
    var language: String?? { state.withLock { $0.language } }

    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        state.withLock { $0.onUpdate = onUpdate; $0.language = .some(language) }
        statusSink.withLock { $0 = onStatus }
        if mode == .live {
            guard gate.allowsAudio else { throw ScopeRestricted() }
            wire.record(.liveSetup, Data(#"{"setup":{"model":"live"}}"#.utf8))
        }
        onStatus(EngineStatus(mode == .live ? "Gemini Live 연결됨" : "이 Mac 에서 인식 중"))
    }

    func push(_ samples: [Float]) async {
        if mode == .live {
            guard gate.allowsAudio else { return }
            // 실제 Live 와 같은 형식으로 16-bit PCM base64 직렬화
            var pcm = Data(capacity: samples.count * 2)
            for s in samples { var v = Int16(max(-1, min(1, s)) * 32_767).littleEndian; withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) } }
            let json = #"{"realtimeInput":{"audio":{"mimeType":"audio/pcm;rate=16000","data":""# + pcm.base64EncodedString() + #""}}}"#
            wire.record(.liveAudio, Data(json.utf8))
        }
        let (n, onUpdate, ids) = state.withLock { s -> (Int, (@Sendable (RecognitionUpdate) -> Void)?, [UUID]) in
            s.pushes += 1
            s.order.append(samples.first ?? -1)
            if s.pushes % 3 == 1 { s.ids.append(UUID()) }
            return (s.pushes, s.onUpdate, s.ids)
        }
        let utterance = (n - 1) / 3
        guard utterance < script.count, let id = ids.last, let onUpdate else { return }
        let text = script[utterance]
        let lang = Lang.containsHangul(text) ? "ko" : "en"
        let translation: String? = mode == .live ? "[live] \(text)" : nil
        switch n % 3 {
        case 1:
            let half = String(text.prefix(max(1, text.count / 2)))
            onUpdate(RecognitionUpdate(id: id, source: half, translation: translation.map { _ in "[live] \(half)" }, language: lang, isFinal: false))
        case 0:
            onUpdate(RecognitionUpdate(id: id, source: text, translation: translation, language: lang, isFinal: true))
        default:
            break
        }
    }

    func setLanguage(_ language: String?) async { state.withLock { $0.language = .some(language) } }

    /// 사용자 정지도 실제 Live 처럼 종료 상태(실패 아님)를 보냅니다.
    func stop() async {
        stopped.increment()
        statusSink.withLock { $0 }?(EngineStatus("통역 중지됨"))
    }

    /// 재연결 소진 같은 종료 실패를 흉내 냅니다.
    func fail(_ message: String) {
        statusSink.withLock { $0 }?(EngineStatus(message, isFailure: true))
    }
}

/// GeminiDecider 와 같은 규칙(취소·게이트 확인 후 전송)으로 요청을 직렬화해 선에 기록.
final class WireDecider: WordDeciding {
    private let wire: Wire
    private let gate: NetworkGate
    private let latch: Latch?

    init(wire: Wire, gate: NetworkGate, latch: Latch? = nil) {
        self.wire = wire
        self.gate = gate
        self.latch = latch
    }

    func choose(context: String, original: String, replacements: [String]) async throws -> String? {
        try Task.checkCancellation()
        guard gate.allowsText else { throw ScopeRestricted() }
        let body = try JSONSerialization.data(withJSONObject: ["context": context, "original": original, "replacements": replacements], options: [.sortedKeys])
        wire.record(.decision, body)
        if let latch { await latch.wait() }
        try Task.checkCancellation()
        return replacements.first
    }
}

@MainActor
final class Harness {
    let wire = Wire()
    let gate = NetworkGate()
    let audio = FakeAudio()
    let translator = FakeTranslator()
    var engines: [ScriptedEngine] = []
    var hasKey = true
    var decisionLatch: Latch?
    let session: InterpreterSession

    static let script = [
        "MARKER_PREV 회의를 시작합니다",        // 후보 없음 (이전 발화 표식)
        "쿠버네티스 클러스터를 올렸어요",        // 후보 1
        "마주 팀이 쿠버네티스를 씁니다",          // 후보 2 그룹
    ]

    init(scope: NetworkScope, script: [String] = Harness.script) {
        var me: Harness?
        let deps = InterpreterSession.Dependencies(
            makeEngine: { [wire, gate] mode in
                guard let me else { throw SessionError.engine("no harness") }
                if mode == .live, !me.hasKey { throw SessionError.missingKey }
                let e = ScriptedEngine(mode: mode, wire: wire, gate: gate, script: script)
                me.engines.append(e)
                return e
            },
            translator: translator,
            makeDecider: { [wire, gate] in
                guard let me, me.hasKey else { return nil }
                return WireDecider(wire: wire, gate: gate, latch: me.decisionLatch)
            },
            audio: audio,
            gate: gate
        )
        session = InterpreterSession(dependencies: deps, mode: scope.mode, decisionEnabled: false)
        me = self
        session.setDictionary([
            DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스"]),
            DictionaryEntry(canonical: "Maju", variants: ["마주"]),
        ])
        if scope.decision { session.setDecisionEnabled(true) }
    }

    var engine: ScriptedEngine? { engines.last }

    func settle() async -> Bool {
        await eventually {
            let store = session.store
            return session.corrections.inFlightCount == 0
                && store.captions.allSatisfy { $0.isFinal && $0.isTranslationCurrent && $0.correctionState != .checking }
        }
    }
}

// MARK: - 네 가지 모드 (시뮬레이션된 선)

@Suite("세션: 네 가지 범위 × 직렬화된 요청 수")
@MainActor
struct SessionScopeTests {
    @Test("범위별로 선에 나간 요청 수가 정확함", arguments: NetworkScope.allCases)
    func fourScopes(scope: NetworkScope) async throws {
        let h = Harness(scope: scope)
        #expect(h.session.scope == scope)
        await h.session.start()
        #expect(h.session.phase == .running)
        h.audio.send(9)
        #expect(await eventually { h.session.store.captions.filter(\.isFinal).count == 3 })
        #expect(await h.settle())
        await h.session.stop()
        #expect(h.session.phase == .idle)

        let engine = try #require(h.engine)
        #expect(engine.mode == scope.mode)
        #expect(engine.pushes == 9)
        #expect(engine.order == (1...9).map(Float.init)) // 순서 보존
        #expect(h.audio.stops >= 1)

        let caps = h.session.store.captions
        #expect(caps.count == 3)

        switch scope {
        case .localOnly:
            #expect(h.wire.total == 0)
            #expect(caps.allSatisfy { $0.translation.hasPrefix("[en] ") })
            #expect(caps.allSatisfy { $0.corrections.isEmpty })
        case .localWithDecision:
            #expect(h.wire.count(.liveSetup) == 0)
            #expect(h.wire.count(.liveAudio) == 0)
            #expect(h.wire.count(.decision) == 3)
        case .live:
            #expect(h.wire.count(.liveSetup) == 1)
            #expect(h.wire.count(.liveAudio) == 9)
            #expect(h.wire.count(.decision) == 0)
            #expect(caps[0].translation.hasPrefix("[live] "))
        case .liveWithDecision:
            #expect(h.wire.count(.liveSetup) == 1)
            #expect(h.wire.count(.liveAudio) == 9)
            #expect(h.wire.count(.decision) == 3)
        }

        if scope.decision {
            // 교정은 같은 자막(UUID)에 적용되고, 일치 부분만 바뀌며, 재번역은 로컬
            #expect(caps[1].source == "Kubernetes 클러스터를 올렸어요")
            #expect(caps[1].translation == "[en] Kubernetes 클러스터를 올렸어요")
            #expect(caps[2].source == "Maju 팀이 Kubernetes를 씁니다")
            #expect(caps[2].corrections.count == 2)
            #expect(caps[0].source == "MARKER_PREV 회의를 시작합니다")
            // 이전 발화의 표식은 어떤 Decision 요청에도 나타나지 않음
            for payload in h.wire.payloads(.decision) {
                #expect(!payload.contains("MARKER_PREV"))
                #expect(!payload.contains("회의를 시작합니다"))
                #expect(!payload.contains("realtimeInput"))
                #expect(payload.utf8.count < 1_024)
            }
        }
    }

    @Test("로컬 전용은 키가 없어도 동작")
    func localWithoutKey() async {
        let h = Harness(scope: .localOnly)
        h.hasKey = false
        await h.session.start()
        #expect(h.session.errorMessage == nil)
        h.audio.send(3)
        #expect(await eventually { h.session.store.captions.first?.isTranslationCurrent == true && h.session.store.captions.first?.isFinal == true })
        await h.session.stop()
        #expect(h.wire.total == 0)
    }

    @Test("키 없이 Live 는 시작하지 않고 아무것도 보내지 않음")
    func liveWithoutKey() async {
        let h = Harness(scope: .live)
        h.hasKey = false
        await h.session.start()
        #expect(h.session.phase == .idle)
        #expect(h.session.errorMessage == SessionError.missingKey.errorDescription)
        #expect(h.wire.total == 0)
        #expect(h.audio.starts.isEmpty)
    }

    @Test("키 없이 교정을 켜면 거부")
    func decisionWithoutKey() {
        let h = Harness(scope: .localOnly)
        h.hasKey = false
        h.session.setDecisionEnabled(true)
        #expect(!h.session.decisionEnabled)
        #expect(!h.gate.allowsText)
    }
}

// MARK: - 즉시 제한·취소

@Suite("세션: 즉시 범위 축소와 오래된 응답 취소")
@MainActor
struct SessionRestrictionTests {
    @Test("Live → 로컬 전환: 같은 호출 안에서 오디오 차단, 이후 조각은 로컬로만")
    func liveToLocal() async throws {
        let h = Harness(scope: .live)
        await h.session.start()
        h.audio.send(3)
        #expect(await eventually { h.engine?.pushes == 3 })
        let live = try #require(h.engine)
        #expect(h.gate.allowsAudio)

        let switching = Task { await h.session.setMode(.local) }
        // setMode 의 동기 부분이 끝난 직후 (첫 await 이전) 게이트는 이미 닫힘
        await Task.yield()
        #expect(!h.gate.allowsAudio)
        let sentAtSwitch = h.wire.count(.liveAudio)
        await switching.value

        #expect(h.session.activeMode == .local)
        #expect(live.stopped.count == 1)
        h.audio.send(6)
        #expect(await eventually { h.engine?.pushes == 6 && h.engine?.mode == .local })
        #expect(h.wire.count(.liveAudio) == sentAtSwitch)
        #expect(sentAtSwitch == 3)
        await h.session.stop()
    }

    @Test("정지: 이후 오디오가 Live 로 나가지 않음")
    func stopBlocksAudio() async {
        let h = Harness(scope: .live)
        await h.session.start()
        h.audio.send(2)
        #expect(await eventually { h.engine?.pushes == 2 })
        await h.session.stop()
        #expect(!h.gate.allowsAudio)
        h.audio.send(5) // 스트림은 이미 끝남
        try? await Task.sleep(for: .milliseconds(30))
        #expect(h.wire.count(.liveAudio) == 2)
    }

    @Test("교정 끄기: 대기 중 응답은 버리고 새 요청도 없음")
    func decisionOffMidFlight() async {
        let h = Harness(scope: .localWithDecision)
        let latch = Latch()
        h.decisionLatch = latch
        h.session.setDecisionEnabled(false)
        h.session.setDecisionEnabled(true) // 새 latch 로 decider 재구성
        await h.session.start()
        h.audio.send(6) // 두 번째 발화에 후보
        #expect(await eventually { h.wire.count(.decision) == 1 })
        h.session.setDecisionEnabled(false)
        #expect(!h.gate.allowsText)
        latch.open()
        h.audio.send(3) // 세 번째 발화 (후보 2개) — 꺼져 있으므로 요청 없음
        #expect(await eventually { h.session.store.captions.filter(\.isFinal).count == 3 })
        try? await Task.sleep(for: .milliseconds(50))
        await h.session.stop()
        #expect(h.wire.count(.decision) == 1)
        #expect(h.session.store.captions.allSatisfy { $0.corrections.isEmpty })
        #expect(h.session.store.captions[1].source == "쿠버네티스 클러스터를 올렸어요")
    }

    @Test("교정 재번역 중 끄기: 재번역 결과도 적용하지 않음")
    func decisionOffDuringRetranslation() async {
        let latch = Latch()
        let wire = Wire()
        let gate = NetworkGate()
        let audio = FakeAudio()
        let translator = FakeTranslator(latch: latch)
        let deps = InterpreterSession.Dependencies(
            makeEngine: { mode in ScriptedEngine(mode: mode, wire: wire, gate: gate, script: Harness.script) },
            translator: translator,
            makeDecider: { WireDecider(wire: wire, gate: gate) },
            audio: audio, gate: gate)
        let session = InterpreterSession(dependencies: deps, mode: .local, decisionEnabled: true)
        session.setDictionary([DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스"])])
        await session.start()
        audio.send(6)
        // 일반 번역 + 교정 재번역이 모두 latch 에서 대기
        #expect(await eventually { wire.count(.decision) == 1 && translator.texts.contains("Kubernetes 클러스터를 올렸어요") })
        session.setDecisionEnabled(false)
        latch.open()
        #expect(await eventually { session.store.captions.count == 2 && session.store.captions.allSatisfy(\.isTranslationCurrent) })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(session.store.captions[1].source == "쿠버네티스 클러스터를 올렸어요")
        #expect(session.store.captions[1].corrections.isEmpty)
        await session.stop()
    }

    @Test("방향 변경은 실행 중 엔진에 즉시 전달")
    func directionPropagates() async {
        let h = Harness(scope: .localOnly)
        await h.session.start()
        await h.session.setDirection(.koToEn)
        #expect(h.engine?.language == .some("ko"))
        await h.session.setDirection(.auto)
        #expect(h.engine?.language == .some(nil))
        await h.session.stop()
    }

    @Test("방향을 바꾼 뒤 늦게 온 이전 언어 최종 결과는 원래 언어로 번역")
    func delayedFinalAfterDirectionSwitch() async throws {
        let h = Harness(scope: .localOnly, script: ["hello there friend"])
        await h.session.setDirection(.enToKo)
        await h.session.start()
        h.audio.send(1) // 중간 결과 (en)
        #expect(await eventually { h.session.store.captions.count == 1 })
        await h.session.setDirection(.koToEn) // 사용자가 방향 전환
        h.audio.send(2) // 이전 발화의 늦은 최종 결과 (엔진은 en 으로 보고)
        #expect(await eventually { h.session.store.captions.first?.isFinal == true })
        #expect(await h.settle())
        let c = try #require(h.session.store.captions.first)
        #expect(c.sourceLanguage == "en")
        #expect(c.targetLanguage == "ko")
        #expect(c.translation == "[ko] hello there friend")
        await h.session.stop()
    }

    @Test("마이크 변경은 캡처만 다시 시작 (엔진 유지)")
    func deviceChange() async {
        let h = Harness(scope: .localOnly)
        await h.session.start()
        await h.session.setDevice("usb-mic")
        #expect(h.audio.starts == [nil, "usb-mic"])
        #expect(h.engines.count == 1)
        h.audio.send(3)
        #expect(await eventually { h.engine?.pushes == 3 })
        await h.session.stop()
    }

    @Test("Live 종료 실패(재연결 소진): 입력 차단 → 대기 상태, 즉시 다시 시작 가능")
    func liveTerminalFailure() async throws {
        let h = Harness(scope: .live)
        await h.session.start()
        h.audio.send(3)
        #expect(await eventually { h.engine?.pushes == 3 })
        let failed = try #require(h.engine)
        failed.fail("연결 실패: 재연결 6회 실패")
        #expect(await eventually { h.session.phase == .idle })
        #expect(h.session.errorMessage == "연결 실패: 재연결 6회 실패")
        #expect(!h.gate.allowsAudio)
        #expect(h.audio.stops >= 1)
        #expect(failed.stopped.count == 1)
        let sent = h.wire.count(.liveAudio)
        h.audio.send(3) // 스트림이 닫혀 아무 데도 가지 않음
        try? await Task.sleep(for: .milliseconds(30))
        #expect(h.wire.count(.liveAudio) == sent)

        // 바로 다시 시작
        await h.session.start()
        #expect(h.session.phase == .running)
        #expect(h.session.errorMessage == nil)
        #expect(h.engines.count == 2)
        h.audio.send(3)
        #expect(await eventually { h.engine?.pushes == 3 })
        await h.session.stop()
    }

    @Test("사용자 정지의 종료 상태는 오류가 아님")
    func userStopIsNotFailure() async {
        let h = Harness(scope: .live)
        await h.session.start()
        await h.session.stop()
        #expect(h.session.phase == .idle)
        #expect(h.session.errorMessage == nil)
        #expect(h.session.status == "통역 중지됨")
    }

    @Test("이전 엔진의 늦은 실패는 새 엔진을 멈추지 않음")
    func staleFailureIgnored() async throws {
        let h = Harness(scope: .live)
        await h.session.start()
        let old = try #require(h.engine)
        await h.session.setMode(.local)
        old.fail("연결 실패: 늦게 도착")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(h.session.phase == .running)
        #expect(h.session.activeMode == .local)
        await h.session.stop()
    }

    @Test("마이크 입력이 예기치 않게 끝나면 대기 상태로 돌아감")
    func inputEndedStops() async {
        let h = Harness(scope: .localOnly)
        await h.session.start()
        h.audio.endUnexpectedly()
        #expect(await eventually { h.session.phase == .idle })
        #expect(h.session.errorMessage?.contains("마이크") == true)
        #expect(h.engine?.stopped.count == 1)
    }

    @Test("연속 시작/정지 반복 후에도 깨끗하게 정리")
    func repeatedStartStop() async {
        let h = Harness(scope: .localOnly)
        for _ in 0..<5 {
            await h.session.start()
            h.audio.send(1)
            await h.session.stop()
        }
        #expect(h.session.phase == .idle)
        #expect(h.engines.count == 5)
        #expect(h.engines.allSatisfy { $0.stopped.count == 1 })
        #expect(h.audio.stops >= 5)
        #expect(!h.gate.allowsAudio)
    }
}

// MARK: - 느린 모델 불러오기 중 정지 (Cohere 2B 첫 로드 등)

/// 시작이 오래 걸리는 엔진: 취소될 때까지(또는 `release` 까지) `start` 에서 기다립니다.
final class SlowStartEngine: SpeechEngine {
    let mode: ProcessingMode
    let started = Counter()
    let cancelled = Counter()
    let stops = Counter()
    private let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)

    init(mode: ProcessingMode) { self.mode = mode }

    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        started.increment()
        onStatus(EngineStatus("모델 불러오는 중…"))
        if mode == .local {
            // 로컬 모델 불러오기처럼: 호출자가 취소되면 기다림을 멈춤.
            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch {
                cancelled.increment()
                throw CancellationError()
            }
        } else {
            // Live 연결처럼: 취소와 무관하게 끝까지 진행.
            await withCheckedContinuation { c in gate.withLock { $0 = c } }
        }
    }

    func release() { gate.withLock { $0 }?.resume() }
    func push(_ samples: [Float]) async {}
    func setLanguage(_ language: String?) async {}
    func stop() async { stops.increment() }
}

@Suite("세션: 모델 불러오는 중 정지")
@MainActor
struct SlowStartTests {
    @Test("로컬 모델을 불러오는 중 정지하면 기다리지 않고 취소, 오류 표시 없음, 바로 다시 시작 가능")
    func stopCancelsLocalLoad() async throws {
        var engines: [SlowStartEngine] = []
        let audio = FakeAudio()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { mode in let e = SlowStartEngine(mode: mode); engines.append(e); return e },
            translator: FakeTranslator(), makeDecider: { nil }, audio: audio, gate: NetworkGate())
        let session = InterpreterSession(dependencies: deps, mode: .local)
        let start = Task { await session.start() }
        #expect(await eventually { session.phase == .starting && engines.first?.started.count == 1 })
        let t0 = Date()
        await session.stop()
        #expect(Date().timeIntervalSince(t0) < 2)
        #expect(await start.value == false)
        #expect(session.phase == .idle)
        #expect(session.errorMessage == nil)
        #expect(engines.first?.cancelled.count == 1)
        #expect(audio.starts.isEmpty)   // 마이크는 열지 않음
        // 다시 시작하면 새 엔진으로 시작 단계에 들어감.
        let again = Task { await session.start() }
        #expect(await eventually { engines.count == 2 && session.phase == .starting })
        await session.stop()
        _ = await again.value
        #expect(session.phase == .idle)
    }

    @Test("Gemini Live 연결 중 정지는 이전처럼 연결이 끝난 뒤 정지 (취소하지 않음)")
    func stopDoesNotCancelLiveStart() async throws {
        var engines: [SlowStartEngine] = []
        let gate = NetworkGate()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { mode in let e = SlowStartEngine(mode: mode); engines.append(e); return e },
            translator: FakeTranslator(), makeDecider: { nil }, audio: FakeAudio(), gate: gate)
        let session = InterpreterSession(dependencies: deps, mode: .live)
        let start = Task { await session.start() }
        #expect(await eventually { engines.first?.started.count == 1 })
        let stop = Task { await session.stop() }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(session.phase == .starting)
        #expect(!gate.allowsAudio)            // 정지를 누른 즉시 오디오 전송은 막힘 (이전과 같음)
        engines.first?.release()
        await stop.value
        _ = await start.value
        #expect(session.phase == .idle)
        #expect(engines.first?.cancelled.count == 0)
    }
}

@Suite("세션: 통역 중 로컬 모델 자동 전환")
@MainActor
struct LocalModelReloadTests {
    private final class EventLog: Sendable {
        private let items = Mutex<[String]>([])
        func append(_ item: String) { items.withLock { $0.append(item) } }
        var snapshot: [String] { items.withLock { $0 } }
    }

    @MainActor
    private final class Selection {
        var model = "turbo"
        var fail: Error?
        var engines: [NamedEngine] = []
    }

    private final class NamedEngine: SpeechEngine {
        let mode: ProcessingMode = .local
        let name: String
        let log: EventLog
        let pushes = Mutex<[Int]>([])
        let delay: Bool
        let failWith: Error?

        init(name: String, log: EventLog, delay: Bool = false, failWith: Error? = nil) {
            self.name = name
            self.log = log
            self.delay = delay
            self.failWith = failWith
        }

        func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                   onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
            log.append("start:\(name)")
            if let failWith { throw failWith }
            if delay {
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch {
                    log.append("cancel:\(name)")
                    throw CancellationError()
                }
            }
            onStatus(EngineStatus("이 Mac 에서 인식 중 · \(name)"))
        }

        func push(_ samples: [Float]) async {
            if let tag = samples.first { pushes.withLock { $0.append(Int(tag)) } }
        }
        func setLanguage(_ language: String?) async {}
        func stop() async { log.append("stop:\(name)") }
    }

    @Test("실행 중 로컬 모델 변경 시 이전 엔진을 먼저 정리한 뒤 새 모델로 자동 재시작하고 마이크는 유지")
    func reloadsInOrderAndKeepsMic() async throws {
        let log = EventLog()
        let state = Selection()
        let audio = FakeAudio()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in
                let e = NamedEngine(name: state.model, log: log)
                state.engines.append(e)
                return e
            },
            translator: FakeTranslator(), makeDecider: { nil }, audio: audio, gate: NetworkGate()
        )
        let session = InterpreterSession(dependencies: deps, mode: .local)
        await session.start()
        audio.send(1)
        #expect(await eventually { state.engines.first?.pushes.withLock { $0 } == [1] })

        state.model = "cohere-nano"
        await session.reloadLocalEngine()
        #expect(session.phase == .running)
        #expect(session.activeMode == .local)
        #expect(session.errorMessage == nil)
        #expect(audio.starts.count == 1) // 마이크 캡처는 끊지 않고 유지
        #expect(log.snapshot == ["start:turbo", "stop:turbo", "start:cohere-nano"])

        audio.send(2)
        #expect(await eventually { state.engines.last?.pushes.withLock { $0 } == [2] })
        #expect(state.engines.first?.pushes.withLock { $0 } == [1]) // 이전 모델에는 더 이상 오디오가 가지 않음
        await session.stop()
    }

    @Test("대기 중이거나 Gemini Live 중에는 로컬 모델을 바꿔도 세션을 건드리지 않음")
    func noopWhenIdleOrLive() async {
        let h = Harness(scope: .localOnly)
        await h.session.reloadLocalEngine()
        #expect(h.session.phase == .idle)
        #expect(h.engines.isEmpty)

        let live = Harness(scope: .live)
        await live.session.start()
        let countBefore = live.engines.count
        await live.session.reloadLocalEngine()
        #expect(live.session.phase == .running)
        #expect(live.session.activeMode == .live)
        #expect(live.engines.count == countBefore)
        await live.session.stop()
    }

    @Test("느린 새 모델 불러오기 중 정지하거나 다른 모델로 다시 바꾸면 이전 로드를 취소하고 정상 전환")
    func cancelOrSupersedeSlowReload() async throws {
        let log = EventLog()
        let state = Selection()
        let slowModels: Set<String> = ["cohere-2b"]
        let audio = FakeAudio()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in
                NamedEngine(name: state.model, log: log, delay: slowModels.contains(state.model))
            },
            translator: FakeTranslator(), makeDecider: { nil }, audio: audio, gate: NetworkGate()
        )
        let session = InterpreterSession(dependencies: deps, mode: .local)
        await session.start()

        // 1) 느린 모델(cohere-2b) 로드 중 → 빠른 모델(q5)로 다시 변경
        state.model = "cohere-2b"
        let slowReload = Task { await session.reloadLocalEngine() }
        #expect(await eventually { log.snapshot.contains("start:cohere-2b") && session.phase == .starting })

        state.model = "q5"
        await session.reloadLocalEngine()
        await slowReload.value
        #expect(session.phase == .running)
        #expect(session.errorMessage == nil)
        #expect(log.snapshot == ["start:turbo", "stop:turbo", "start:cohere-2b", "cancel:cohere-2b", "start:q5"])

        // 2) 느린 모델 로드 중 사용자가 정지 누름 → 오류 없이 즉시 대기 상태
        state.model = "cohere-2b"
        let slowReload2 = Task { await session.reloadLocalEngine() }
        #expect(await eventually { log.snapshot.filter { $0 == "start:cohere-2b" }.count == 2 })
        await session.stop()
        await slowReload2.value
        #expect(session.phase == .idle)
        #expect(session.errorMessage == nil)
    }

    @Test("미설치 모델로 전환하면 이전 모델을 정리하고 오류를 표시한 뒤 대기 상태로 돌아감")
    func uninstalledModelTearsDownCleanly() async {
        let log = EventLog()
        let state = Selection()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in NamedEngine(name: state.model, log: log, failWith: state.fail) },
            translator: FakeTranslator(), makeDecider: { nil }, audio: FakeAudio(), gate: NetworkGate()
        )
        let session = InterpreterSession(dependencies: deps, mode: .local)
        await session.start()

        state.model = "cohere-2b"
        state.fail = SessionError.modelNotInstalled("Cohere Transcribe 2.0 (2B)")
        await session.reloadLocalEngine()
        #expect(session.phase == .idle)
        #expect(session.errorMessage?.contains("Cohere Transcribe 2.0 (2B)") == true)
        #expect(log.snapshot == ["start:turbo", "stop:turbo", "start:cohere-2b"])
    }
}
