import Foundation
import MajuCore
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

/// 표에 있는 원문은 그 번역으로, 없으면 "[ko] 원문" 으로 번역합니다.
/// `failing` 원문은 실패하고, `blocked` 원문은 그 문(latch)이 열릴 때까지 기다립니다.
private final class ScriptedTranslator: TextTranslator {
    let table: [String: String]
    let failing: Set<String>
    let blocked: [String: Latch]

    init(table: [String: String] = [:], failing: Set<String> = [], blocked: [String: Latch] = [:]) {
        self.table = table
        self.failing = failing
        self.blocked = blocked
    }

    func translate(_ text: String, from: String, to: String) async throws -> String {
        if let latch = blocked[text] { await latch.wait() }
        if failing.contains(text) { throw NSError(domain: "Scripted", code: 1) }
        return table[text] ?? "[\(to)] \(text)"
    }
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

    @discardableResult
    func live(_ id: UUID, _ source: String, _ translation: String, _ language: String, final: Bool) -> ApplyResult {
        apply(.init(id: id, source: source, translation: translation, language: language, isFinal: final),
              engine: .live, fixedLanguage: nil)
    }

    func fail(_ id: UUID) {
        if let c = caption(id) { markTranslationFailed(id: id, revision: c.revision, message: "번역 실패") }
    }

    /// 자막 창 한 장면: "작은 줄 | 크게 보이는 자막들". 작은 줄이 없으면 "—".
    func screen(_ names: [UUID: String]) -> String {
        let s = shown
        let top = s.previous.map { "\(names[$0.id] ?? "?") \($0.translation)" } ?? "—"
        return "\(top) | " + s.active.map { names[$0.id] ?? "?" }.joined(separator: " ")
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

    @Test("빠른 영/한 차례: 바로 앞 차례가 끝났으면 작은 줄, 번역을 기다리면 작은 줄 없이 크게 남았다가 끝나면 올라감")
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
        #expect(store.shown.previous == nil)                          // 두 차례 전 A 는 남기지 않음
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

    @Test("바로 앞 차례가 번역 실패·중간 번역만 있는 최종이면 작은 줄을 비우고 더 앞 차례로 건너뛰지 않음")
    func placeholdersNeverPinned() {
        let store = CaptionStore()
        let a = UUID(), failed = UUID(), stale = UUID(), now = UUID()
        store.add(a, "One.", "en", final: true, translation: "하나.")
        store.add(failed, "Two.", "en", final: true)
        store.markTranslationFailed(id: failed, revision: 1, message: "언어 팩 필요")
        store.add(stale, "셋", "ko", final: false)
        #expect(store.shown.previous == nil)                            // 바로 앞(failed)이 실패: A 로 건너뛰지 않음
        #expect(store.shown.active.map(\.id) == [failed, stale])
        store.add(stale, "셋", "ko", final: false, translation: "Three")
        store.add(stale, "셋입니다.", "ko", final: true)                  // 최종 원문의 번역은 아직
        #expect(store.caption(stale)?.translation == "Three")
        store.add(now, "Four", "en", final: false)
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [stale, now])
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

    /// 사용자 보고 재현: 새 자막은 계속 나오는데 위의 작은 줄이 몇 차례 전의 "감사합니다." 에 머묾.
    /// 고치기 전 규칙(앞 자막 중 번역이 끝난 가장 최근 자막을 끝없이 거슬러 찾음)에서는 A 뒤의 차례들이 번역 실패·대기·
    /// Live 최종 전이면 아래 장면들의 작은 줄이 모두 "A 감사합니다." 였습니다.
    @Test("재현: 진짜 '감사합니다.'(A) 뒤 차례들의 번역이 실패·대기·늦어도 작은 줄이 A 에 머물지 않고, 늦은 결과로 되살아나지 않음")
    func thankYouIsNotPinned() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let names = [a: "A", b: "B", c: "C", d: "D", e: "E"]
        var frames: [String] = []
        func snap() { frames.append(store.screen(names)) }

        store.add(a, "Thank", "en", final: false); snap()
        store.add(a, "Thank you.", "en", final: true, translation: "감사합니다."); snap()
        store.add(b, "그럼 배포", "ko", final: false, translation: "Then the deploy"); snap()
        store.add(b, "그럼 배포 로그부터 볼게요.", "ko", final: true); snap()     // 번역 대기
        store.fail(b); snap()                                                // 번역 실패
        store.add(c, "Sure", "en", final: false); snap()
        store.add(c, "Sure, let me open", "en", final: false, translation: "네, 열어 볼게요"); snap()
        store.add(c, "Sure, let me open the dashboard.", "en", final: true); snap()   // 번역 대기 (늦어짐)
        store.add(d, "대시보드에", "ko", final: false); snap()
        store.add(d, "대시보드에 오류가 두 건", "ko", final: false, translation: "Two errors on the dashboard"); snap()
        store.add(d, "대시보드에 오류가 두 건 있네요.", "ko", final: true); snap()      // 번역 대기
        store.fail(d); snap()                                                // 실패
        store.add(e, "Which", "en", final: false); snap()
        store.add(e, "Which service is it?", "en", final: false); snap()
        // 오래된 차례의 늦은 결과: B·C 의 번역이 늦게 끝나고 A 가 교정되어도 작은 줄은 바로 앞(D)만 봅니다.
        store.applyTranslation(id: b, revision: store.caption(b)!.revision, text: "Let's start with the deploy logs."); snap()
        store.applyTranslation(id: c, revision: store.caption(c)!.revision, text: "네, 대시보드를 열게요."); snap()
        #expect(store.applyCorrection(id: a, expectedRevision: store.caption(a)!.revision, source: "Thank you.",
                                      segments: [.text("Thank you.")], records: [], translation: "감사합니다!")); snap()
        // 바로 앞(D)의 번역이 늦게 끝나면 그때 D 가 작은 줄로 올라감.
        store.applyTranslation(id: d, revision: store.caption(d)!.revision, text: "There are two errors on the dashboard."); snap()
        store.add(e, "Which service is it?", "en", final: true, translation: "어느 서비스인가요?"); snap()

        #expect(frames == [
            "— | A",
            "— | A",
            "A 감사합니다. | B",
            "A 감사합니다. | B",
            "A 감사합니다. | B",                       // B 가 지금 자막일 때 A 는 바로 앞 차례 (정직한 문맥)
            "— | B C",                                // 고치기 전: "A 감사합니다. | B C"
            "— | B C",
            "— | B C",
            "— | C D",                                // 고치기 전: "A 감사합니다. | C D"
            "— | C D",
            "— | C D",
            "— | C D",
            "— | D E",                                // 고치기 전: "A 감사합니다. | D E"
            "— | D E",
            "— | D E",                                // 늦은 B: 고치기 전 "B Let's start with the deploy logs. | D E"
            "— | D E",                                // 늦은 C: 고치기 전 "C 네, 대시보드를 열게요. | D E"
            "— | D E",                                // A 교정: 되살아나지 않음
            "D There are two errors on the dashboard. | E",
            "D There are two errors on the dashboard. | E",
        ])
        #expect(store.shown.previous?.translation != "감사합니다.")
    }

    @Test("늦게 끝난 바로 앞 차례(B)는 C 가 시작된 뒤에도 올라가고, 더 늦게 끝난 A 는 B 를 밀어내지 못함")
    func lateImmediatePriorWins() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let names = [a: "A", b: "B", c: "C", d: "D"]
        store.add(a, "Thank you.", "en", final: true)                       // A 번역 대기
        store.add(b, "그럼 시작할게요.", "ko", final: true)                    // B 번역 대기
        store.add(c, "Okay", "en", final: false)                            // C 지금 자막
        #expect(store.screen(names) == "— | B C")
        store.applyTranslation(id: b, revision: 1, text: "Let's begin.")    // B 늦게 끝남
        #expect(store.screen(names) == "B Let's begin. | C")
        store.applyTranslation(id: a, revision: 1, text: "감사합니다.")       // A 는 더 늦게 끝남
        #expect(store.screen(names) == "B Let's begin. | C")               // 고치기 전에도 B (A 가 B 를 밀어내지 못함)
        // C 의 여러 번 수정(중간 결과·최종·번역·교정 확인)은 새 차례가 아님.
        store.add(c, "Okay, go", "en", final: false, translation: "좋아요, 가요")
        store.add(c, "Okay, go ahead.", "en", final: true)
        store.add(c, "Okay, go ahead.", "en", final: true, translation: "좋아요, 시작하세요.")
        #expect(store.setCorrectionState(id: c, revision: 3, .checking))
        #expect(store.screen(names) == "B Let's begin. | C")
        store.add(d, "네", "ko", final: false)
        #expect(store.screen(names) == "C 좋아요, 시작하세요. | D")
    }

    @Test("고치기 전에는 늦게 끝난 오래된 A 가 바로 앞 B 가 대기 중일 때 작은 줄로 되살아났음: 이제는 비워 둠")
    func lateOlderDoesNotResurrect() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID()
        let names = [a: "A", b: "B", c: "C"]
        store.add(a, "Thank you.", "en", final: true)
        store.add(b, "그럼 시작할게요.", "ko", final: true)
        store.add(c, "Okay", "en", final: false)
        store.applyTranslation(id: a, revision: 1, text: "감사합니다.")       // A 가 먼저 늦게 끝남 (B 는 아직)
        #expect(store.screen(names) == "— | B C")                          // 고치기 전: "A 감사합니다. | B C"
        store.fail(b)
        #expect(store.screen(names) == "— | B C")
    }

    @Test("같은 사람이 이어 말한 두 차례도 ID 가 다르면 별개 차례")
    func sameSpeakerTurns() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID()
        store.add(a, "First point.", "en", final: true, translation: "첫째.")
        store.add(b, "Second point.", "en", final: true, translation: "둘째.")
        store.add(c, "Third", "en", final: false)
        #expect(store.shown.previous?.id == b)
        #expect(store.shown.active.map(\.id) == [c])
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
        // 같은 Live 번역은 늘어난 원문을 덮지 않으므로(오래된 조각) 원문 전체 로컬 보완을 기다리는 동안 크게 남고,
        // 보완이 끝나면 다시 작은 줄로 올라감.
        let late = store.live(a, "Good morning, thanks for coming.", "좋은 아침입니다. 감사합니다.", "en", final: true)
        #expect(late.needsTranslation)
        #expect(store.caption(a)?.translation == "좋은 아침입니다. 감사합니다.")
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [a, b])
        store.applyTranslation(id: a, revision: store.caption(a)!.revision, text: "좋은 아침입니다. 와 주셔서 감사합니다.")
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.previous?.hasFinishedTranslation == true)
        #expect(store.shown.active.map(\.id) == [b])
        store.live(b, "어제 올렸어요", "I set it up yesterday", "ko", final: false)
        store.live(c, "Really", "", "en", final: false)
        #expect(store.shown.previous == nil)                          // 바로 앞 B 가 아직 최종 전: A 로 건너뛰지 않음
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

    @Test("철회: 바로 앞이 대기 중이면 작은 줄이 비었다가, 철회 뒤에는 새 지금 자막의 바로 앞 차례로")
    func retractedCurrentAfterPending() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), noise = UUID()
        store.add(a, "Thank you.", "en", final: true, translation: "감사합니다.")
        store.add(b, "둘입니다.", "ko", final: true)                    // 번역 대기
        store.add(noise, "Thank", "en", final: false)
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [b, noise])
        store.add(noise, "", "en", final: true)                       // 잡음 철회 → B 가 다시 지금 자막
        #expect(store.shown.previous?.id == a)
        #expect(store.shown.active.map(\.id) == [b])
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
    @Test("로컬: 영/한을 빠르게 주고받는 동안 작은 줄은 바로 앞 차례만, 늦게 끝난 오래된 차례로 되돌아가지 않음")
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
        #expect(store.shown.previous == nil)                            // B 는 아직 "번역 중…": A 로 건너뛰지 않음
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
        #expect(pinned == [nil, a, nil, c])

        session.clearCaptions()
        #expect(store.shown == OverlayCaptions())
        await session.stop()
    }

    @Test("로컬 재현: '감사합니다.' 뒤 차례의 번역이 실패·대기여도 작은 줄이 A 에 머물지 않고, 늦은 B 는 C 뒤에 올라가며 A 는 밀어내지 못함")
    func localThankYou() async throws {
        let thanks = "Thank you.", bText = "그럼 배포 로그부터 볼게요.", cText = "Sure, let me open the dashboard."
        let dText = "대시보드에 오류가 두 건 있네요."
        let lateB = Latch()
        let translator = ScriptedTranslator(table: [thanks: "감사합니다.", bText: "Let's start with the deploy logs."],
                                            failing: [cText], blocked: [bText: lateB])
        let (session, engine) = manualSession(mode: .local, translator: translator)
        await session.start()
        let e = try #require(engine())
        let store = session.store
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let names = [a: "A", b: "B", c: "C", d: "D"]

        e.emit(a, "Thank", "en", final: false)
        e.emit(a, thanks, "en", final: true)
        #expect(await eventually { store.caption(a)?.translation == "감사합니다." && store.caption(a)?.hasFinishedTranslation == true })
        e.emit(b, "그럼 배포", "ko", final: false)
        e.emit(b, bText, "ko", final: true)                              // 번역이 붙잡힘 (늦게 끝남)
        #expect(await eventually { store.caption(b)?.isFinal == true })
        #expect(store.screen(names) == "A 감사합니다. | B")
        e.emit(c, "Sure", "en", final: false)
        #expect(await eventually { store.caption(c) != nil })
        #expect(store.screen(names) == "— | B C")                       // 고치기 전: "A 감사합니다. | B C"
        // 늦은 B 가 C 가 시작된 뒤에 끝나면 B 가 올라감.
        lateB.open()
        #expect(await eventually { store.caption(b)?.hasFinishedTranslation == true })
        #expect(store.screen(names) == "B Let's start with the deploy logs. | C")
        // C 는 여러 번 바뀐 뒤 번역 실패, D 가 이어짐.
        e.emit(c, "Sure, let me", "en", final: false)
        e.emit(c, cText, "en", final: true)
        #expect(await eventually {
            if case .failed = store.caption(c)?.translationStatus { true } else { false }
        })
        #expect(store.screen(names) == "B Let's start with the deploy logs. | C")
        e.emit(d, "대시보드에", "ko", final: false)
        #expect(await eventually { store.caption(d) != nil })
        #expect(store.screen(names) == "— | C D")                       // 고치기 전: "B Let's start … | C D"
        e.emit(d, dText, "ko", final: true)
        #expect(await eventually { store.caption(d)?.hasFinishedTranslation == true })
        #expect(store.screen(names) == "— | C D")
        #expect(store.shown.current?.translation == "[en] \(dText)")
        await session.stop()
    }

    @Test("로컬: A·B 번역이 모두 늦을 때 C 뒤에 끝난 B 가 올라가고, 그 뒤 끝난 A 는 B 를 밀어내지 못함")
    func localLateFinishes() async throws {
        let aText = "Thank you.", bText = "그럼 시작할게요."
        let lateA = Latch(), lateB = Latch()
        let translator = ScriptedTranslator(table: [aText: "감사합니다.", bText: "Let's begin."],
                                            blocked: [aText: lateA, bText: lateB])
        let (session, engine) = manualSession(mode: .local, translator: translator)
        await session.start()
        let e = try #require(engine())
        let store = session.store
        let a = UUID(), b = UUID(), c = UUID()
        let names = [a: "A", b: "B", c: "C"]
        e.emit(a, aText, "en", final: true)
        e.emit(b, bText, "ko", final: true)
        e.emit(c, "Okay", "en", final: false)
        #expect(await eventually { store.caption(c) != nil })
        #expect(store.screen(names) == "— | B C")
        lateB.open()
        #expect(await eventually { store.caption(b)?.hasFinishedTranslation == true })
        #expect(store.screen(names) == "B Let's begin. | C")
        lateA.open()
        #expect(await eventually { store.caption(a)?.hasFinishedTranslation == true })
        #expect(store.screen(names) == "B Let's begin. | C")
        e.emit(c, "Okay, go ahead.", "en", final: true)
        #expect(await eventually { store.caption(c)?.hasFinishedTranslation == true })
        #expect(store.screen(names) == "B Let's begin. | C")
        await session.stop()
    }

    @Test("Live: 번역이 들어오는 앞 차례와 새 차례가 겹치면 작은 줄은 비우고 앞 차례를 크게, 최종이 되면 위로")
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
        #expect(store.shown.previous == nil)
        #expect(store.shown.active.map(\.id) == [b, c])
        e.emit(b, "어제 올렸어요", "ko", final: true, translation: "I set it up yesterday.")
        #expect(await eventually { store.caption(b)?.isFinal == true })
        #expect(store.shown.previous?.id == b)
        #expect(store.shown.active.map(\.id) == [c])
        await session.stop()
    }

    @Test("Live 재현: '감사합니다.' 뒤 최종의 보완 번역이 실패하고 다음 차례들이 최종 전이어도 작은 줄이 A 에 머물지 않음")
    func liveThankYou() async throws {
        let bFinal = "그럼 배포 로그부터 볼게요."
        let (session, engine) = manualSession(mode: .live, translator: ScriptedTranslator(failing: [bFinal]))
        await session.start()
        let e = try #require(engine())
        let store = session.store
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let names = [a: "A", b: "B", c: "C", d: "D"]

        e.emit(a, "Thank you", "en", final: false, translation: "감사합니다")
        e.emit(a, "Thank you.", "en", final: true, translation: "감사합니다.")
        #expect(await eventually { store.caption(a)?.hasFinishedTranslation == true })
        // B: 중간 번역은 왔지만 최종 원문이 바뀌고 번역 없이 최종 → 로컬 보완 번역이 실패.
        e.emit(b, "그럼 배포", "ko", final: false, translation: "Then the deploy")
        e.emit(b, bFinal, "ko", final: true)
        #expect(await eventually {
            if case .failed = store.caption(b)?.translationStatus { true } else { false }
        })
        #expect(store.screen(names) == "A 감사합니다. | B")
        // C, D: 앞 차례 응답 뒤에야 번역이 오는 최종 전 차례들.
        e.emit(c, "Sure", "en", final: false)
        e.emit(c, "Sure, let me open", "en", final: false, translation: "네, 열어 볼게요")
        #expect(await eventually { store.caption(c)?.translation == "네, 열어 볼게요" })
        #expect(store.screen(names) == "— | B C")                       // 고치기 전: "A 감사합니다. | B C"
        e.emit(d, "대시보드에", "ko", final: false)
        #expect(await eventually { store.caption(d) != nil })
        #expect(store.screen(names) == "— | C D")                       // 고치기 전: "A 감사합니다. | C D"
        e.emit(d, "대시보드에 오류가", "ko", final: false, translation: "Errors on the dashboard")
        #expect(await eventually { store.caption(d)?.translation == "Errors on the dashboard" })
        #expect(store.screen(names) == "— | C D")
        // 늦은 C 최종: 바로 앞 차례라 올라감. 그 뒤 A 의 늦은 재전송은 C 를 밀어내지 못함.
        e.emit(c, "Sure, let me open the dashboard.", "en", final: true, translation: "네, 대시보드를 열게요.")
        #expect(await eventually { store.caption(c)?.isFinal == true })
        #expect(store.screen(names) == "C 네, 대시보드를 열게요. | D")
        e.emit(a, "Thank you so much.", "en", final: true, translation: "정말 감사합니다.")
        #expect(await eventually { store.caption(a)?.translation == "정말 감사합니다." })
        #expect(store.screen(names) == "C 네, 대시보드를 열게요. | D")
        await session.stop()
    }
}
