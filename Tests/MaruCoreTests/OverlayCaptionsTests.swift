import Foundation
import MaruCore
import Synchronization
import Testing

/// 테스트가 직접 인식 업데이트를 보내는 엔진. 세션의 실제 경로(이벤트 → 저장소 → 번역·교정)를 그대로 탑니다.
final class ManualEngine: SpeechEngine {
    let mode: ProcessingMode
    private let sink = Mutex<(@Sendable (RecognitionUpdate) -> Void)?>(nil)

    init(mode: ProcessingMode) { self.mode = mode }

    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        sink.withLock { $0 = onUpdate }
    }

    func emit(_ id: UUID, _ source: String, _ language: String, final: Bool, translation: String? = nil) {
        sink.withLock { $0 }?(RecognitionUpdate(id: id, source: source, translation: translation,
                                                language: language, isFinal: final))
    }

    func push(_ samples: [Float]) async {}
    func setLanguage(_ language: String?) async {}
    func stop() async {}
}

@MainActor
private func manualSession(mode: ProcessingMode, translator: TextTranslator) -> (InterpreterSession, () -> ManualEngine?) {
    let engines = Mutex<[ManualEngine]>([])
    let deps = InterpreterSession.Dependencies(
        makeEngine: { mode in
            let e = ManualEngine(mode: mode)
            engines.withLock { $0.append(e) }
            return e
        },
        translator: translator,
        makeDecider: { nil },
        audio: FakeAudio(),
        gate: NetworkGate())
    let session = InterpreterSession(dependencies: deps, mode: mode)
    return (session, { engines.withLock { $0.last } })
}

@MainActor
private extension CaptionStore {
    var shown: OverlayCaptions { OverlayCaptions.select(captions) }

    func add(_ id: UUID, _ source: String, _ language: String, final: Bool, translation: String? = nil) {
        apply(.init(id: id, source: source, language: language, isFinal: final), engine: .local, fixedLanguage: nil)
        if let translation, let c = caption(id) { applyTranslation(id: id, revision: c.revision, text: translation) }
    }

    func live(_ id: UUID, _ source: String, _ translation: String, _ language: String, final: Bool) {
        apply(.init(id: id, source: source, translation: translation, language: language, isFinal: final),
              engine: .live, fixedLanguage: nil)
    }
}

@Suite("자막 창 이전 번역: 고르는 규칙")
@MainActor
struct OverlayCaptionsTests {
    @Test("빈 저장소·첫 자막: 이전 번역 없음, 첫 자막만 크게")
    func emptyAndFirst() {
        let store = CaptionStore()
        #expect(store.shown == OverlayCaptions())
        let a = UUID()
        store.add(a, "Good morning.", "en", final: true, translation: "좋은 아침입니다.")
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [a])
    }

    @Test("빠른 영/한 차례: 지금 자막이 인식 중이거나 번역을 기다려도 직전 차례의 끝난 번역이 남음")
    func rapidTurns() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID()
        store.add(a, "Good morning.", "en", final: true, translation: "좋은 아침입니다.")
        store.add(b, "어제", "ko", final: false)                       // 인식 중, 번역 없음
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.current?.id == b)
        store.add(b, "어제 클러스터를 올렸어요.", "ko", final: true)      // 최종, 번역 대기 ("번역 중…")
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.active.map(\.id) == [b])
        store.add(c, "How long", "en", final: false)                  // B 번역이 끝나기 전에 C 시작
        #expect(store.shown.previous?.id == a)                        // 자리 표시는 남기지 않음
        #expect(store.shown.active.map(\.id) == [b, c])               // 끝나지 않은 B 는 지금 자막 위에 크게
        store.applyTranslation(id: b, revision: 2, text: "I set up the cluster yesterday.")
        #expect(store.shown.previous?.id == b)                        // 끝나면 이전 번역 줄로 올라감
        #expect(store.shown.previous?.translation == "I set up the cluster yesterday.")
        #expect(store.shown.active.map(\.id) == [c])
    }

    @Test("지금 자막의 중간 결과·번역 갱신·최종·교정은 새 차례가 아님 (이전 번역이 그대로)")
    func revisionsAreNotTurns() {
        let store = CaptionStore()
        let a = UUID(), b = UUID()
        store.add(a, "Good morning.", "en", final: true, translation: "좋은 아침입니다.")
        store.add(b, "쿠버네티스", "ko", final: false, translation: "Cubernetis")
        store.add(b, "쿠버네티스 클러스터를", "ko", final: false, translation: "Cubernetis cluster")
        store.add(b, "쿠버네티스 클러스터를 올렸어요.", "ko", final: true, translation: "I set up a Cubernetis cluster.")
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.current?.id == b)
        // 교정 확인 중에도, 교정이 적용된 뒤에도 차례는 그대로.
        #expect(store.setCorrectionState(id: b, revision: 3, .checking))
        #expect(store.shown.previous?.id == a)
        #expect(store.applyCorrection(id: b, expectedRevision: 3, source: "Kubernetes 클러스터를 올렸어요.",
                                      segments: [.text("Kubernetes 클러스터를 올렸어요.")], records: [],
                                      translation: "I set up a Kubernetes cluster."))
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.current?.translation == "I set up a Kubernetes cluster.")
        // 같은 최종을 다시 받아도(중복) 무시.
        store.add(b, "쿠버네티스 클러스터를 올렸어요.", "ko", final: true)
        #expect(store.shown.active.map(\.id) == [b])
        #expect(store.shown.previous?.id == a)
    }

    @Test("이전 번역 줄의 자막이 교정되면 같은 줄에서 교정 뒤 번역으로 바뀜")
    func correctionOfPinned() {
        let store = CaptionStore()
        let a = UUID(), b = UUID()
        store.add(a, "쿠버네티스 올렸어요.", "ko", final: true, translation: "I set up Cubernetis.")
        store.add(b, "Really?", "en", final: false)
        #expect(store.shown.previous?.translation == "I set up Cubernetis.")
        #expect(store.applyCorrection(id: a, expectedRevision: 1, source: "Kubernetes 올렸어요.",
                                      segments: [.text("Kubernetes 올렸어요.")], records: [],
                                      translation: "I set up Kubernetes."))
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.previous?.translation == "I set up Kubernetes.")
        #expect(store.shown.current?.id == b)
    }

    @Test("번역 실패·빈 번역·중간 번역만 있는 최종은 이전 번역으로 남기지 않음")
    func placeholdersNeverPinned() {
        let store = CaptionStore()
        let a = UUID(), failed = UUID(), stale = UUID(), now = UUID()
        store.add(a, "One.", "en", final: true, translation: "하나.")
        store.add(failed, "Two.", "en", final: true)
        store.markTranslationFailed(id: failed, revision: 1, message: "언어 팩 필요")
        store.add(stale, "셋", "ko", final: false, translation: "Three")
        store.add(stale, "셋입니다.", "ko", final: true)                  // 최종 원문의 번역은 아직
        #expect(store.caption(stale)?.translation == "Three")
        store.add(now, "Four", "en", final: false)
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.active.map(\.id) == [stale, now])           // 크게는 최근 2개까지
        #expect(store.caption(failed)?.hasFinishedTranslation == false)
        #expect(store.caption(stale)?.hasFinishedTranslation == false)
    }

    @Test("번역이 늦게 끝난 더 오래된 자막이 이전 번역을 뒤로 되돌리지 않음")
    func outOfOrderTranslationStaysForward() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        store.add(a, "One.", "en", final: true, translation: "하나.")
        store.add(b, "둘입니다.", "ko", final: true)                    // 번역 대기 (오래 걸림)
        store.add(c, "Three.", "en", final: true, translation: "셋.")  // 짧아서 먼저 끝남
        store.add(d, "넷", "ko", final: false)
        #expect(store.shown.previous?.id == c)
        #expect(store.shown.active.map(\.id) == [d])
        store.applyTranslation(id: b, revision: 1, text: "It's two.")
        #expect(store.shown.previous?.id == c)
    }

    @Test("Live: 앞 차례 번역이 들어오는 중에 다음 차례가 시작되면 앞 차례는 크게 남고, 최종이 되면 위로 올라감")
    func liveOverlap() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID()
        store.live(a, "Good morning", "", "en", final: false)
        store.live(a, "Good morning, thanks", "좋은 아침입니다", "en", final: false)
        store.live(b, "어제", "", "ko", final: false)                   // 다음 차례 시작 (A 는 아직 최종 전)
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [a, b])
        store.live(a, "Good morning, thanks", "좋은 아침입니다. 감사합니다.", "en", final: false)
        #expect(store.shown.active.first?.translation == "좋은 아침입니다. 감사합니다.")
        store.live(a, "Good morning, thanks", "좋은 아침입니다. 감사합니다.", "en", final: true)
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.active.map(\.id) == [b])
        // 드물게 최종 뒤 늦은 입력으로 같은 차례를 다시 보냄: 새 차례가 아님.
        store.live(a, "Good morning, thanks for coming.", "좋은 아침입니다. 감사합니다.", "en", final: true)
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.previous?.hasFinishedTranslation == true)
        #expect(store.shown.active.map(\.id) == [b])
        store.live(b, "어제 올렸어요", "I set it up yesterday", "ko", final: false)
        store.live(c, "Really", "", "en", final: false)
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.active.map(\.id) == [b, c])
        store.live(b, "어제 올렸어요", "I set it up yesterday.", "ko", final: true)
        #expect(store.shown.previous?.id == b)
        #expect(store.shown.active.map(\.id) == [c])
    }

    @Test("인식 중이던 지금 자막이 철회되면 그 앞 자막이 다시 지금 자막")
    func retractedCurrent() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), noise = UUID()
        store.add(a, "One.", "en", final: true, translation: "하나.")
        store.add(b, "둘.", "ko", final: true, translation: "Two.")
        store.add(noise, "Thank you.", "en", final: false)
        #expect(store.shown.previous?.id == b)
        store.add(noise, "", "en", final: true)
        #expect(store.caption(noise) == nil)
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.current?.id == b)
    }

    @Test("자막 지우기: 이전 번역도 함께 사라지고, 다음 자막은 이전 번역 없이 시작")
    func clearDiscardsContext() {
        let store = CaptionStore()
        let a = UUID(), b = UUID()
        store.add(a, "One.", "en", final: true, translation: "하나.")
        store.add(b, "Two", "en", final: false)
        #expect(store.shown.previous?.id == a)
        store.clear()
        #expect(store.shown == OverlayCaptions())
        let c = UUID()
        store.add(c, "셋", "ko", final: false)
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [c])
    }
}

@Suite("자막 창 이전 번역: 세션 경로 (빠른 차례)")
@MainActor
struct OverlayCaptionsSessionTests {
    @Test("로컬: 영/한을 빠르게 주고받는 동안 이전 번역은 앞으로만 바뀌고, 지우면 사라짐")
    func localRapidTurns() async throws {
        let latch = Latch()
        let slow = "어제 클러스터를 새로 올렸어요."
        let (session, engine) = manualSession(mode: .local, translator: SelectiveTranslator(blocked: [slow], latch: latch))
        await session.start()
        let e = try #require(engine())
        let store = session.store
        var pinned: [UUID?] = []
        func record() { if pinned.last != .some(store.shown.previous?.id) { pinned.append(store.shown.previous?.id) } }

        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        e.emit(a, "Good morning", "en", final: false)
        e.emit(a, "Good morning, everyone.", "en", final: true)
        #expect(await eventually { store.caption(a)?.hasFinishedTranslation == true })
        record()
        e.emit(b, "어제", "ko", final: false)
        e.emit(b, slow, "ko", final: true)                              // 번역이 오래 걸림
        #expect(await eventually { store.caption(b)?.isFinal == true })
        record()
        #expect(store.shown.previous?.id == a)
        e.emit(c, "How long", "en", final: false)
        #expect(await eventually { store.caption(c) != nil })
        record()
        #expect(store.shown.previous?.id == a)                          // B 는 아직 "번역 중…"
        #expect(store.shown.active.map(\.id) == [b, c])
        e.emit(c, "How long did it take?", "en", final: true)
        #expect(await eventually { store.caption(c)?.hasFinishedTranslation == true })
        e.emit(d, "두 시간", "ko", final: false)
        #expect(await eventually { store.caption(d) != nil })
        record()
        #expect(store.shown.previous?.id == c)
        #expect(store.shown.previous?.translation == "[ko] How long did it take?")
        latch.open()
        #expect(await eventually { store.caption(b)?.hasFinishedTranslation == true })
        record()
        #expect(store.shown.previous?.id == c)                          // 늦게 끝난 B 로 되돌아가지 않음
        #expect(pinned == [nil, a, c])

        session.clearCaptions()
        #expect(store.shown == OverlayCaptions())
        await session.stop()
    }

    @Test("Live: 번역이 들어오는 앞 차례와 새 차례가 겹쳐도 이전 번역은 최종이 된 차례만, 한 번씩 앞으로")
    func liveOverlap() async throws {
        let (session, engine) = manualSession(mode: .live, translator: FakeTranslator())
        await session.start()
        let e = try #require(engine())
        let store = session.store
        let a = UUID(), b = UUID(), c = UUID()
        e.emit(a, "Good morning", "en", final: false)
        e.emit(a, "Good morning", "en", final: false, translation: "좋은 아침")
        e.emit(b, "어제", "ko", final: false)
        #expect(await eventually { store.caption(b) != nil })
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [a, b])
        e.emit(a, "Good morning", "en", final: true, translation: "좋은 아침입니다.")
        #expect(await eventually { store.caption(a)?.isFinal == true })
        #expect(store.shown.previous?.id == a)
        e.emit(b, "어제 올렸어요", "ko", final: false, translation: "I set it up")
        e.emit(c, "Really", "en", final: false)
        #expect(await eventually { store.caption(c) != nil })
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.active.map(\.id) == [b, c])
        e.emit(b, "어제 올렸어요", "ko", final: true, translation: "I set it up yesterday.")
        #expect(await eventually { store.caption(b)?.isFinal == true })
        #expect(store.shown.previous?.id == b)
        #expect(store.shown.active.map(\.id) == [c])
        await session.stop()
    }
}
