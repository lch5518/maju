import Foundation
@testable import MaruCore
import Synchronization
import Testing

/// 저장소 + 스케줄러를 세션과 같은 방식(apply → handle)으로 묶은 시험대.
@MainActor
final class Bench {
    let store = CaptionStore()
    let clock = ManualClock()
    let translator: ControlledTranslator
    let scheduler: TranslationScheduler
    let id = UUID()
    /// 번역 칸이 바뀔 때마다 기록 (깜빡임·빈칸 확인용).
    private(set) var shown: [String] = []

    init(translator: ControlledTranslator = ControlledTranslator(), delay: Double = 2) {
        self.translator = translator
        scheduler = TranslationScheduler(store: store, translator: translator, timing: clock.timing(delay: delay))
    }

    var caption: Caption? { store.caption(id) }

    @discardableResult
    func feed(_ source: String, native: String? = nil, language: String = "en", final: Bool = false,
              engine: ProcessingMode = .local) -> CaptionStore.ApplyResult {
        let r = store.apply(.init(id: id, source: source, translation: native, language: language, isFinal: final),
                            engine: engine, fixedLanguage: nil)
        if r.outcome != .ignored { scheduler.handle(id, r) }
        note()
        return r
    }

    func note() {
        let t = caption?.translation ?? ""
        if shown.last != t { shown.append(t) }
    }

    /// 번역기 작업이 끝날 때까지 (그 사이 화면 기록).
    func settle(_ condition: @MainActor () -> Bool = { true }) async -> Bool {
        await eventually(.seconds(3)) {
            self.note()
            return self.scheduler.inFlightCount == 0 && condition()
        }
    }

    /// 수동 시계를 조금씩 움직이며 기다림.
    func advance(_ seconds: Double) async {
        clock.advance(seconds)
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(5))
        note()
    }
}

@Suite("진행형 번역: 로컬", .serialized)
@MainActor
struct ProgressiveLocalTests {
    @Test("안정된 앞 문장은 한 번만 번역하고 꼬리만 다시 번역, 미리보기는 번역 버전을 올리지 않음")
    func reusesStableUnits() async {
        let b = Bench()
        b.feed("Good morning everyone.")
        #expect(await b.settle())
        #expect(b.caption?.translation == "[ko] Good morning everyone.")
        #expect(b.caption?.isPreview == true && b.caption?.translatedRevision == 0)
        b.feed("Good morning everyone. Thanks for joining the call.")
        #expect(await b.settle())
        b.feed("Good morning everyone. Thanks for joining the call. We start")
        #expect(await b.settle())
        // 첫 문장은 처음 번역을 다시 쓰고, 둘째 문장(문맥) + 꼬리만 다시 번역 — 겹침 없음
        #expect(b.caption?.translation == "[ko] Good morning everyone. [ko] Thanks for joining the call. We start")
        #expect(b.translator.texts == ["Good morning everyone.", "Good morning everyone. Thanks for joining the call.",
                                       "Thanks for joining the call. We start"])
        // 끝 낱말이 조동사면 다음 낱말까지 미리보기에서 뺌 (We will → We)
        b.feed("Good morning everyone. Thanks for joining the call. We start, we will")
        #expect(await b.settle())
        #expect(b.translator.texts.last == "Thanks for joining the call. We start, we")
        #expect(b.caption?.isTranslationCurrent == false)
    }

    @Test("원문이 마지막 가설과 같은 최종도 발화 전체를 다시 번역해 미리보기를 바꿈 (초안 ≠ 권위)")
    func finalWithUnchangedSourceRetranslatesFull() async {
        let b = Bench()
        let text = "Good morning everyone. Thanks for joining the call. We will"
        b.feed("Good morning everyone.")
        #expect(await b.settle())
        b.feed("Good morning everyone. Thanks for joining the call.")
        #expect(await b.settle())
        b.feed(text)
        #expect(await b.settle())
        let preview = b.caption!.translation
        let r = b.feed(text, final: true)
        #expect(!r.sourceChanged && r.becameFinal && r.needsTranslation)
        #expect(b.caption?.translation == preview)        // 기다리는 동안 미리보기 유지 (빈칸 없음)
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.translator.texts.last == text)
        #expect(b.caption?.translation == "[ko] \(text)")
        #expect(b.caption?.translationOrigin == .local)
    }

    @Test("짧은 발화: 미리보기가 전체 원문 번역이어도 최종은 다시 권위 번역")
    func shortUtterance() async {
        let b = Bench()
        b.feed("네.", language: "ko")
        #expect(await b.settle())
        b.feed("네.", language: "ko", final: true)
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.translator.texts == ["네.", "네."])
        #expect(b.caption?.translation == "[en] 네." && b.caption?.translationOrigin == .local)
    }

    @Test("느린 번역 중에도 번역 칸이 비거나 이전 내용으로 되돌아가지 않음")
    func noBlankDuringSlowTranslation() async {
        let b = Bench()
        b.feed("Thanks for joining. We")
        #expect(await b.settle())
        let held = b.translator.hold("Thanks for joining. We will start with")
        b.feed("Thanks for joining. We will")
        #expect(await b.settle())
        b.feed("Thanks for joining. We will start with")
        #expect(await eventually { b.translator.texts.last == "Thanks for joining. We will start with" })
        for extra in ["the", "the review", "the review now"] {
            b.feed("Thanks for joining. We will start with \(extra)")
            try? await Task.sleep(for: .milliseconds(20))
            b.note()
        }
        held.open()
        #expect(await b.settle { b.caption?.translation == "[ko] Thanks for joining. We will start with the review now" })
        let nonEmpty = b.shown.drop { $0.isEmpty }
        #expect(!nonEmpty.contains(""))
        // 한 번 보인 조합으로 되돌아가지 않음 (깜빡임 없음)
        #expect(Set(nonEmpty).count == nonEmpty.count, "\(b.shown)")
        // 합치기: 대기 중 들어온 중간 가설은 건너뜀
        #expect(!b.translator.texts.contains("Thanks for joining. We will start with the"))
    }

    @Test("ASR 이 앞 절의 부정·숫자를 고치면 그 미리보기를 무효화하고 다시 번역")
    func revisionOfEarlierClause() async {
        let b = Bench()
        b.feed("Please ship fifteen units today. We")
        #expect(await b.settle())
        b.feed("Please ship fifteen units today. We only")
        #expect(await b.settle())
        b.feed("Please ship fifteen units today. We only need")
        #expect(await b.settle())
        #expect(b.caption?.translation.contains("ship fifteen") == true)
        b.feed("Please don't ship fifty units today. We only need fifty")
        #expect(await b.settle())
        let t = b.caption!.translation
        #expect(t.contains("don't ship fifty") && !t.contains("fifteen"), "\(t)")
    }

    @Test("자막 지우기 뒤 늦게 끝난 미리보기는 같은 id 로 다시 생긴 줄에도 쓰지 않음")
    func staleCallbackAfterClear() async {
        let b = Bench()
        let held = b.translator.hold("old words here")
        b.feed("old words here")
        #expect(await eventually { b.translator.count == 1 })
        b.scheduler.cancelAll()
        b.store.clear()
        b.feed("new words")
        #expect(await b.settle())
        held.open()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(b.caption?.translation == "[ko] new words")
    }

    @Test("최종 뒤 늦게 끝난 미리보기는 권위 번역을 덮지 않음")
    func latePreviewAfterFinal() async {
        let b = Bench()
        let held = b.translator.hold("a b c")
        b.feed("a b c")
        #expect(await eventually { b.translator.count == 1 })
        b.feed("a b c d", final: true)
        held.open()
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.caption?.translation == "[ko] a b c d" && b.caption?.translationOrigin == .local)
        #expect(b.scheduler.stats.fullCalls == 1)
    }
}

@Suite("진행형 번역: Live 미리보기", .serialized)
@MainActor
struct ProgressiveLiveTests {
    @Test("원문만 자주 오고 Live 번역이 없으면 첫 원문 진행부터 정확히 2초 뒤 미리보기 (자주 와도 미뤄지지 않음)")
    func deadlineFromFirstUnmatchedSource() async {
        let b = Bench()
        var words = ["Good"]
        b.feed(words.joined(separator: " "), engine: .live)
        let extra = "morning everyone thanks for joining the Maru planning call today".split(separator: " ")
        for (i, w) in extra.enumerated() {
            await b.advance(0.19)
            words.append(String(w))
            b.feed(words.joined(separator: " "), engine: .live)
            if i < 9 { #expect(b.translator.count == 0, "\(i)") }
        }
        // 10 × 0.19 = 1.9 s: 아직
        #expect(b.translator.count == 0)
        await b.advance(0.1)
        #expect(await b.settle { b.caption?.isPreview == true })
        #expect(b.scheduler.stats.livePreviewsStarted == 1)
        #expect(b.caption?.translation.hasPrefix("[ko] Good morning") == true)
    }

    @Test("같은 Live 번역이 되풀이되고 원문만 앞서면 (오래된 누적 번역) 마감이 미뤄지지 않고 미리보기가 이김")
    func staleNativeAndDuplicatesDoNotPostpone() async {
        let b = Bench()
        b.feed("Good morning", native: "좋은 아침", engine: .live)
        await b.advance(0.5)
        b.feed("Good morning everyone", native: "좋은 아침", engine: .live)   // 원문 진행, 같은 번역
        for _ in 0..<8 {
            await b.advance(0.2)
            b.feed("Good morning everyone", native: "좋은 아침", engine: .live)   // 같은 이벤트 반복 (무시됨)
            b.feed("Good morning everyone", native: "좋은 아침.", engine: .live)  // 문장부호만 다른 번역
        }
        #expect(b.translator.count == 0)
        await b.advance(0.4)   // 0.5 + 2.0
        #expect(await b.settle { b.caption?.isPreview == true })
        #expect(b.caption?.translation == "[ko] Good morning everyone")
        // 같은 Live 번역이 다시 와도 미리보기를 이전 Live 번역으로 되돌리지 않음
        b.feed("Good morning everyone thanks", native: "좋은 아침", engine: .live)
        #expect(b.caption?.isPreview == true)
    }

    @Test("실제로 새 Live 번역이 오면 Live 가 이기고, 그 전에 요청한 늦은 로컬 결과는 버림")
    func genuineNativeWins() async {
        let b = Bench()
        b.feed("Good morning everyone", engine: .live)
        await b.advance(2.0)
        #expect(await b.settle { b.caption?.isPreview == true })
        let held = b.translator.hold("Good morning everyone thanks for")
        b.feed("Good morning everyone thanks for", engine: .live)
        #expect(await eventually { b.translator.texts.last == "Good morning everyone thanks for" })
        b.feed("Good morning everyone thanks for", native: "여러분 좋은 아침입니다", engine: .live)
        #expect(b.caption?.translation == "여러분 좋은 아침입니다" && b.caption?.translationOrigin == .native)
        held.open()
        #expect(await b.settle())
        #expect(b.caption?.translation == "여러분 좋은 아침입니다")
        #expect(b.scheduler.stats.previewsRejected == 1)
        // Live 가 다시 멈추고 원문이 앞서면 새 마감 뒤 다시 미리보기
        await b.advance(0.3)
        b.feed("Good morning everyone thanks for joining", native: "여러분 좋은 아침입니다", engine: .live)
        await b.advance(1.9)
        #expect(b.caption?.translationOrigin == .native)
        await b.advance(0.1)
        #expect(await b.settle { b.caption?.isPreview == true })
        #expect(b.scheduler.stats.livePreviewsStarted == 2)
    }

    @Test("최종 Live 번역은 미리보기를 이기고, 늦은 미리보기 결과는 최종·교정을 덮지 않음")
    func finalNativeWins() async {
        let b = Bench()
        b.feed("Good morning everyone", engine: .live)
        await b.advance(2.0)
        #expect(await b.settle { b.caption?.isPreview == true })
        let held = b.translator.hold("Good morning everyone thanks")
        b.feed("Good morning everyone thanks", engine: .live)
        #expect(await eventually { b.translator.count == 2 })
        b.feed("Good morning everyone thanks", native: "여러분 좋은 아침, 감사합니다", final: true, engine: .live)
        held.open()
        #expect(await b.settle())
        #expect(b.caption?.translation == "여러분 좋은 아침, 감사합니다")
        #expect(b.caption?.isTranslationCurrent == true && b.scheduler.stats.fullCalls == 0)
    }

    @Test("최종에 Live 번역이 없으면 원문 전체로 로컬 보완 (미리보기는 그때까지 유지)")
    func finalFallbackUsesFullSource() async {
        let b = Bench()
        b.feed("Good morning everyone. Thanks", engine: .live)
        await b.advance(2.0)
        #expect(await b.settle { b.caption?.isPreview == true })
        b.feed("Good morning everyone. Thanks for joining.", native: "", final: true, engine: .live)
        #expect(b.caption?.translation.isEmpty == false)
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.caption?.translation == "[ko] Good morning everyone. Thanks for joining.")
        #expect(b.translator.texts.last == "Good morning everyone. Thanks for joining.")
    }

    @Test("언어 팩이 없으면 미리보기만 조용히 꺼지고 Live 는 그대로 (실패 표시·반복 시도 없음)")
    func missingPackKeepsLive() async {
        let b = Bench(translator: ControlledTranslator(missingPairs: ["en>ko"]))
        b.feed("Good morning", native: "좋은 아침", engine: .live)
        await b.advance(0.1)
        b.feed("Good morning everyone", native: "좋은 아침", engine: .live)
        await b.advance(2.0)
        #expect(await b.settle { b.scheduler.stats.previewsUnavailable == 1 })
        #expect(b.caption?.translation == "좋은 아침" && b.caption?.translationOrigin == .native)
        if case .failed = b.caption!.translationStatus { Issue.record("미리보기 실패가 표시됨") }
        let calls = b.translator.count
        for i in 0..<5 {
            await b.advance(0.5)
            b.feed("Good morning everyone \(i)", native: "좋은 아침", engine: .live)
        }
        await b.advance(2.5)
        #expect(await b.settle())
        #expect(b.translator.count == calls)
        b.feed("Good morning everyone 4", native: "여러분 좋은 아침입니다", final: true, engine: .live)
        #expect(b.caption?.translation == "여러분 좋은 아침입니다")
    }

    @Test("Live 번역이 꾸준히 오면 미리보기를 하지 않음 (번역기 호출 0)")
    func steadyNativeNoPreview() async {
        let b = Bench()
        var src = "We"
        var dst = "우리는"
        b.feed(src, native: dst, engine: .live)
        for i in 0..<20 {
            await b.advance(0.5)
            src += " w\(i)"
            if i % 3 == 0 { dst += " 단어\(i)" }
            b.feed(src, native: dst, engine: .live)
        }
        #expect(await b.settle())
        #expect(b.translator.count == 0)
        #expect(b.scheduler.stats.livePreviewsStarted == 0)
    }

    @Test("마감이 걸린 줄이 최종이 되거나 지우면 마감 취소")
    func deadlinesCancelled() async {
        let b = Bench()
        b.feed("Good morning", engine: .live)
        #expect(b.scheduler.pendingDeadlines == 1)
        b.feed("Good morning", native: "좋은 아침", final: true, engine: .live)
        #expect(b.scheduler.pendingDeadlines == 0)
        let other = UUID()
        let r = b.store.apply(.init(id: other, source: "Hello", language: "en", isFinal: false), engine: .live, fixedLanguage: nil)
        b.scheduler.handle(other, r)
        #expect(b.scheduler.pendingDeadlines == 1)
        b.scheduler.cancelAll()
        b.store.clear()
        await b.advance(3)
        #expect(b.translator.count == 0)
    }
}

/// Live 처럼 행동하는, 테스트가 직접 업데이트를 보내는 엔진.
final class ControlledLiveEngine: SpeechEngine {
    let mode: ProcessingMode = .live
    private let sink = Mutex<(@Sendable (RecognitionUpdate) -> Void)?>(nil)
    func start(language: String?, onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        sink.withLock { $0 = onUpdate }
    }
    func push(_ samples: [Float]) async {}
    func setLanguage(_ language: String?) async {}
    func stop() async {}
    func emit(_ u: RecognitionUpdate) { sink.withLock { $0 }?(u) }
}

@Suite("진행형 번역: 세션 경로", .serialized)
@MainActor
struct ProgressiveSessionTests {
    @Test("세션을 거친 Live 미리보기: 2초 마감 → 미리보기 → 새 Live 번역이 이김 → 최종 교정, 미리보기는 Decision 요청 0")
    func sessionLivePreview() async throws {
        let clock = ManualClock()
        let wire = Wire()
        let gate = NetworkGate()
        let translator = ControlledTranslator()
        let engine = ControlledLiveEngine()
        let audio = FakeAudio()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in engine }, translator: translator,
            makeDecider: { WireDecider(wire: wire, gate: gate) }, audio: audio, gate: gate,
            translationTiming: clock.timing())
        let session = InterpreterSession(dependencies: deps, mode: .live, decisionEnabled: true)
        session.setDictionary([DictionaryEntry(canonical: "Maru", variants: ["마루"])])
        await session.start()
        let id = UUID()
        engine.emit(.init(id: id, source: "마루 회의를", language: "ko", isFinal: false))
        #expect(await eventually { session.store.caption(id) != nil })
        for (i, s) in ["마루 회의를 시작합니다.", "마루 회의를 시작합니다. 먼저", "마루 회의를 시작합니다. 먼저 오리온"].enumerated() {
            clock.advance(0.5)
            engine.emit(.init(id: id, source: s, translation: i == 0 ? nil : "", language: "ko", isFinal: false))
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(translator.count == 0)
        clock.advance(0.5)
        #expect(await eventually { session.store.caption(id)?.isPreview == true })
        #expect(wire.count(.decision) == 0)
        engine.emit(.init(id: id, source: "마루 회의를 시작합니다. 먼저 오리온", translation: "Let's start the Maru meeting.",
                          language: "ko", isFinal: false))
        #expect(await eventually { session.store.caption(id)?.translationOrigin == .native })
        engine.emit(.init(id: id, source: "마루 회의를 시작합니다. 먼저 오리온 검토입니다.",
                          translation: "Let's start the Maru meeting. First, the Orion review.", language: "ko", isFinal: true))
        #expect(await eventually { session.store.caption(id)?.correctionState == .applied })
        #expect(wire.count(.decision) == 1)   // 최종에서만
        let c = try #require(session.store.caption(id))
        #expect(c.source.hasPrefix("Maru 회의를"))
        #expect(c.translationOrigin == .correction)
        await session.stop()
    }

    @Test("정지 뒤에는 미리보기를 쓰지 않음 (늦게 끝난 결과 포함), 정지는 그대로 대기 상태")
    func stopCancelsPreviews() async {
        let clock = ManualClock()
        let latch = Latch()
        let translator = ControlledTranslator(holdAll: latch)
        let engine = ControlledLiveEngine()
        let deps = InterpreterSession.Dependencies(
            makeEngine: { _ in engine }, translator: translator, makeDecider: { nil }, audio: FakeAudio(),
            gate: NetworkGate(), translationTiming: clock.timing())
        let session = InterpreterSession(dependencies: deps, mode: .live)
        await session.start()
        let id = UUID()
        engine.emit(.init(id: id, source: "Good morning everyone", language: "en", isFinal: false))
        try? await Task.sleep(for: .milliseconds(20))
        clock.advance(2)
        #expect(await eventually { translator.count == 1 })
        await session.stop()
        latch.open()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(session.store.caption(id)?.translation == "")
        #expect(session.phase == .idle)
        clock.advance(5)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(translator.count == 1)
    }
}

/// 검수 지적 (1): 오래된 같은 Live 조각이 최종을 덮어 되돌리는 경우, (2) 숫자 문장부호.
@Suite("진행형 번역: 오래된 Live 조각과 최종, 숫자 문장부호", .serialized)
@MainActor
struct StaleNativeFinalTests {
    let first = "We start the review,"
    let both = "We start the review, then Daniel tests the build."
    let nativeFirst = "검토를 시작합니다,"

    @Test("Live 가 첫 절만 번역 → 원문이 둘째 절까지 앞섬 → 미리보기가 둘 다 덮음 → 같은 Live 조각으로 시간 초과·정지 최종: 되돌리지 않고 전체 로컬 보완")
    func previewThenSameNativeFinal() async {
        let b = Bench()
        b.feed(first, native: nativeFirst, engine: .live)
        await b.advance(0.3)
        b.feed(both, native: nativeFirst, engine: .live)
        await b.advance(2.0)
        #expect(await b.settle { b.caption?.isPreview == true })
        let preview = b.caption!.translation
        #expect(preview.contains("Daniel"))
        let held = b.translator.hold(both)
        let r = b.feed(both, native: nativeFirst, final: true, engine: .live)
        #expect(r.becameFinal && r.needsTranslation)
        #expect(b.caption?.translation == preview)          // 조각으로 되돌리지 않음
        #expect(b.caption?.isTranslationCurrent == false)
        #expect(await eventually { b.translator.texts.last == both })
        held.open()
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.caption?.translation == "[ko] \(both)" && b.caption?.translationOrigin == .local)
    }

    @Test("미리보기 없이 (마감 전에 최종): 원문이 앞섰으면 같은 Live 조각 대신 전체 로컬 보완, 그동안 조각을 보임")
    func noPreviewSameNativeFinal() async {
        let b = Bench()
        b.feed(first, native: nativeFirst, engine: .live)
        await b.advance(0.3)
        b.feed(both, native: nativeFirst, engine: .live)
        await b.advance(0.5)
        #expect(b.translator.count == 0)
        let held = b.translator.hold(both)
        b.feed(both, native: nativeFirst, final: true, engine: .live)
        #expect(b.caption?.translation == nativeFirst && b.caption?.isTranslationCurrent == false)
        held.open()
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.caption?.translation == "[ko] \(both)")
        #expect(b.scheduler.pendingDeadlines == 0)
    }

    @Test("늦게 고쳐진 최종 원문 (같은 Live 번역): 새 원문 전체를 로컬 보완")
    func lateFinalSourceChange() async {
        let b = Bench()
        b.feed(first, native: nativeFirst, engine: .live)
        b.feed(first, native: nativeFirst, final: true, engine: .live)
        #expect(b.caption?.isTranslationCurrent == true && b.caption?.translation == nativeFirst)
        #expect(b.translator.count == 0)
        let r = b.feed(both, native: nativeFirst, final: true, engine: .live)
        #expect(r.sourceChanged && r.needsTranslation)
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.caption?.translation == "[ko] \(both)")
        // 문장부호만 고친 늦은 최종은 같은 원문 → Live 번역 그대로
        let c = Bench()
        c.feed(first, native: nativeFirst, engine: .live)
        c.feed(first, native: nativeFirst, final: true, engine: .live)
        let r2 = c.feed("We start the review.", native: nativeFirst, final: true, engine: .live)
        #expect(r2.sourceChanged && !r2.needsTranslation)
        #expect(c.caption?.isTranslationCurrent == true && c.translator.count == 0)
    }

    @Test("최종에 실제로 새 Live 번역이 오면 기다리던 로컬 보완보다 우선 (늦게 끝난 보완은 버림)")
    func genuineNativeSupersedesFallback() async {
        let b = Bench()
        b.feed(first, native: nativeFirst, engine: .live)
        b.feed(both, native: nativeFirst, engine: .live)
        let held = b.translator.hold(both)
        b.feed(both, native: nativeFirst, final: true, engine: .live)
        #expect(await eventually { b.translator.count == 1 })
        let full = "검토를 시작합니다, 그다음 다니엘이 빌드를 시험합니다."
        b.feed(both, native: full, final: true, engine: .live)
        #expect(b.caption?.translation == full && b.caption?.isTranslationCurrent == true)
        held.open()
        #expect(await b.settle())
        #expect(b.caption?.translation == full && b.caption?.translationOrigin == .native)
    }

    @Test("원문이 그대로인 맞물린 같은 Live 번역의 최종은 Live 번역 그대로 (번역기 호출 0)")
    func matchedUnchangedNativeFinal() async {
        let b = Bench()
        b.feed(first, engine: .live)
        b.feed(first, native: nativeFirst, engine: .live)
        b.feed(first, native: nativeFirst, engine: .live)
        b.feed(first, native: nativeFirst, final: true, engine: .live)
        #expect(b.caption?.isTranslationCurrent == true && b.caption?.translation == nativeFirst)
        #expect(await b.settle())
        #expect(b.translator.count == 0)
    }

    @Test("번역이 입력 전사보다 먼저 오면 늦게 온 원문은 같은 오디오의 전사로 봄 (불필요한 보완 없음)")
    func outputBeforeInput() async {
        let b = Bench()
        b.feed("", native: "안녕하세요 여러분", engine: .live)
        b.feed("Hello everyone", native: "안녕하세요 여러분", engine: .live)
        b.feed("Hello everyone", native: "안녕하세요 여러분", final: true, engine: .live)
        #expect(b.caption?.isTranslationCurrent == true)
        #expect(await b.settle())
        #expect(b.translator.count == 0)
    }

    @Test("언어 팩이 없어 로컬 보완이 실패하면 실패 문구 대신 마지막 Live 번역으로 최종")
    func fallbackFailureKeepsNative() async {
        let b = Bench(translator: ControlledTranslator(missingPairs: ["en>ko"]))
        b.feed(first, native: nativeFirst, engine: .live)
        b.feed(both, native: nativeFirst, engine: .live)
        b.feed(both, native: nativeFirst, final: true, engine: .live)
        #expect(await b.settle { b.caption?.isTranslationCurrent == true })
        #expect(b.caption?.translation == nativeFirst && b.caption?.translationStatus == .done)
    }

    @Test("숫자 문장부호는 뜻: 1.5≠15, −15≠15, 10:30≠1030; 천 단위 쉼표·끝 마침표는 같음")
    func meaningText() {
        #expect(MeaningText.differs("1.5 units", "15 units"))
        #expect(MeaningText.differs("-15도", "15도"))
        #expect(MeaningText.differs("−15", "15"))
        #expect(MeaningText.differs("10:30", "1030"))
        #expect(MeaningText.differs("3-5개", "35개"))
        #expect(MeaningText.differs("1,5", "15"))
        #expect(MeaningText.differs("50%", "50"))
        #expect(MeaningText.differs("Can we?", "Can we."))
        #expect(!MeaningText.differs("12,000 dollars", "12000 dollars"))
        #expect(!MeaningText.differs("We need 15.", "we need 15"))
        #expect(!MeaningText.differs("안녕하세요.", "안녕하세요"))
        #expect(!MeaningText.differs("Min-jun", "Minjun"))
        #expect(!MeaningText.differs("10 a.m.", "10 am"))
    }

    @Test("Live 번역의 숫자 문장부호만 바뀌어도 새 Live 번역 (미리보기를 이김)")
    func nativeNumberPunctuationIsProgress() async {
        let b = Bench()
        b.feed("We need 15 units", native: "1.5개가 필요합니다", engine: .live)
        await b.advance(0.2)
        b.feed("We need 15 units today", native: "1.5개가 필요합니다", engine: .live)
        await b.advance(2.0)
        #expect(await b.settle { b.caption?.isPreview == true })
        let r = b.feed("We need 15 units today", native: "15개가 필요합니다", engine: .live)
        #expect(r.nativeProgress)
        #expect(b.caption?.translation == "15개가 필요합니다")
        let p = b.feed("We need 15 units today", native: "15개가 필요합니다.", engine: .live)
        #expect(!p.nativeProgress)
    }

    @Test("확정된 절의 1.5 가 15 로 고쳐지면 그 절의 기억된 번역을 무효화")
    func numberRevisionInvalidatesClause() async {
        let b = Bench()
        b.feed("We need 1.5 units today. Then")
        #expect(await b.settle())
        b.feed("We need 1.5 units today. Then we")
        #expect(await b.settle())
        b.feed("We need 1.5 units today. Then we go")
        #expect(await b.settle())
        #expect(b.caption?.translation.hasPrefix("[ko] We need 1.5 units today.") == true)
        b.feed("We need 15 units today. Then we go home")
        #expect(await b.settle())
        let t = b.caption!.translation
        #expect(t.contains("15 units") && !t.contains("1.5"), "\(t)")
    }
}
