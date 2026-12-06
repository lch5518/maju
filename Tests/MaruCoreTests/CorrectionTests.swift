import Foundation
import MaruCore
import Testing

@Suite("세대 펜싱 교정 + 버전 관리 번역")
@MainActor
struct CorrectionTests {
    let k8s = DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스"])

    func makeFinal(_ store: CaptionStore, _ text: String) -> UUID {
        let id = UUID()
        store.apply(.init(id: id, source: text, language: "ko", isFinal: true), engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: id, revision: 1, text: "before")
        return id
    }

    func coordinator(_ store: CaptionStore, translator: TextTranslator, decider: WordDeciding) -> CorrectionCoordinator {
        let c = CorrectionCoordinator(store: store, translator: translator)
        c.dictionary = [k8s]
        c.setDecider(decider)
        c.setEnabled(true)
        return c
    }

    @Test("채택 → 일치 부분만 교체, 로컬 재번역, 같은 자막에 원자적 적용, 전/후 기록")
    func adoption() async {
        let store = CaptionStore()
        let translator = FakeTranslator()
        let decider = FakeDecider { $0.replacements.first }
        let c = coordinator(store, translator: translator, decider: decider)
        let id = makeFinal(store, "쿠버네티스를 씁니다")
        c.finalized(id)
        #expect(store.caption(id)?.correctionState == .checking)
        #expect(await eventually { store.caption(id)?.correctionState == .applied })
        let cap = store.caption(id)!
        #expect(cap.id == id)
        #expect(cap.source == "Kubernetes를 씁니다")
        #expect(cap.translation == "[en] Kubernetes를 씁니다")
        #expect(cap.corrections.count == 1)
        #expect(cap.corrections[0].original == "쿠버네티스")
        #expect(cap.corrections[0].replacement == "Kubernetes")
        #expect(cap.corrections[0].translationBefore == "before")
        #expect(cap.corrections[0].translationAfter == "[en] Kubernetes를 씁니다")
        #expect(decider.all == [.init(context: "쿠버네티스를 씁니다", original: "쿠버네티스", replacements: ["Kubernetes"])])
        #expect(c.appliedCount == 1)
    }

    @Test("기권(nil)·후보 밖 답·오류·시간 초과는 원문 유지")
    func fallbacks() async {
        for answer in [nil, "Kubernetis", "ERROR", "SLOW"] as [String?] {
            let store = CaptionStore()
            let decider = FakeDecider { _ in
                if answer == "ERROR" { throw URLError(.timedOut) }
                if answer == "SLOW" { try await Task.sleep(for: .seconds(30)) }
                return answer
            }
            let c = coordinator(store, translator: FakeTranslator(), decider: decider)
            c.timeout = .milliseconds(100)
            let id = makeFinal(store, "쿠버네티스 최고")
            c.finalized(id)
            #expect(await eventually { store.caption(id)?.correctionState == .kept }, "answer=\(answer ?? "nil")")
            #expect(store.caption(id)?.source == "쿠버네티스 최고")
            #expect(store.caption(id)?.translation == "before")
        }
    }

    @Test("후보가 없으면 Decision 을 호출하지 않음")
    func noCandidatesNoRequest() async {
        let store = CaptionStore()
        let decider = FakeDecider { _ in "Kubernetes" }
        let c = coordinator(store, translator: FakeTranslator(), decider: decider)
        let id = makeFinal(store, "오늘 날씨 좋네요")
        c.finalized(id)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(decider.count == 0)
        #expect(store.caption(id)?.correctionState == CorrectionState.none)
    }

    @Test("중간 결과에는 교정하지 않음")
    func interimNotCorrected() async {
        let store = CaptionStore()
        let decider = FakeDecider { _ in "Kubernetes" }
        let c = coordinator(store, translator: FakeTranslator(), decider: decider)
        let id = UUID()
        store.apply(.init(id: id, source: "쿠버네티스", language: "ko", isFinal: false), engine: .local, fixedLanguage: nil)
        c.finalized(id)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(decider.count == 0)
    }

    @Test("Decision 응답 대기 중 끄면 응답이 와도 적용하지 않음")
    func offDuringDecision() async {
        let store = CaptionStore()
        let latch = Latch()
        let decider = FakeDecider { r in await latch.wait(); return r.replacements.first }
        let translator = FakeTranslator()
        let c = coordinator(store, translator: translator, decider: decider)
        let id = makeFinal(store, "쿠버네티스 배포")
        c.finalized(id)
        #expect(await eventually { decider.count == 1 })
        c.setEnabled(false)
        #expect(c.inFlightCount == 0)
        latch.open()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(store.caption(id)?.source == "쿠버네티스 배포")
        #expect(store.caption(id)?.correctionState == .kept)
        #expect(translator.callCount == 0)
    }

    @Test("로컬 재번역 중 끄면 재번역 결과를 적용하지 않음")
    func offDuringRetranslation() async {
        let store = CaptionStore()
        let latch = Latch()
        let translator = FakeTranslator(latch: latch)
        let decider = FakeDecider { $0.replacements.first }
        let c = coordinator(store, translator: translator, decider: decider)
        let id = makeFinal(store, "쿠버네티스 배포")
        c.finalized(id)
        #expect(await eventually { translator.callCount == 1 })
        c.setEnabled(false)
        latch.open()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(store.caption(id)?.source == "쿠버네티스 배포")
        #expect(store.caption(id)?.translation == "before")
        #expect(c.appliedCount == 0)
    }

    @Test("대기 중 원문이 바뀌면(새 버전) 이전 교정은 버림")
    func staleRevision() async {
        let store = CaptionStore()
        let latch = Latch()
        let decider = FakeDecider { r in await latch.wait(); return r.replacements.first }
        let c = coordinator(store, translator: FakeTranslator(), decider: decider)
        let id = makeFinal(store, "쿠버네티스 배포")
        c.finalized(id)
        #expect(await eventually { decider.count == 1 })
        // 엔진이 같은 UUID 로 최종 원문을 다시 보냄 → 새 버전
        store.apply(.init(id: id, source: "다른 문장", language: "ko", isFinal: true), engine: .local, fixedLanguage: nil)
        latch.open()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(store.caption(id)?.source == "다른 문장")
        #expect(c.appliedCount == 0)
    }

    @Test("키 삭제(decider 제거)도 즉시 취소")
    func deciderRemoved() async {
        let store = CaptionStore()
        let latch = Latch()
        let decider = FakeDecider { r in await latch.wait(); return r.replacements.first }
        let c = coordinator(store, translator: FakeTranslator(), decider: decider)
        let id = makeFinal(store, "쿠버네티스")
        c.finalized(id)
        #expect(await eventually { decider.count == 1 })
        let gen = c.generation
        c.setDecider(nil)
        #expect(c.generation == gen + 1)
        latch.open()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(store.caption(id)?.source == "쿠버네티스")
    }

    @Test("번역 스케줄러: 자막당 하나만 실행, 끝나면 최신 버전 재번역")
    func translationCoalescing() async {
        let store = CaptionStore()
        let latch = Latch()
        let translator = FakeTranslator(latch: latch)
        let scheduler = TranslationScheduler(store: store, translator: translator)
        let id = UUID()
        for (i, text) in ["a", "a b", "a b c"].enumerated() {
            store.apply(.init(id: id, source: text, language: "en", isFinal: i == 2), engine: .local, fixedLanguage: nil)
            scheduler.request(id)
        }
        #expect(await eventually { translator.callCount == 1 })
        try? await Task.sleep(for: .milliseconds(20))
        #expect(translator.callCount == 1) // 실행 중에는 추가 호출 없음
        latch.open()
        #expect(await eventually { store.caption(id)?.isTranslationCurrent == true })
        #expect(store.caption(id)?.translation == "[ko] a b c")
        #expect(translator.texts == ["a", "a b c"])
    }

    @Test("스케줄러: 중간 결과 번역이 최종 뒤에 끝나도 최종에는 최종 번역만 표시")
    func schedulerStaleInterimThenFinal() async {
        let store = CaptionStore()
        let first = Latch()
        let translator = SelectiveTranslator(blocked: ["a"], latch: first)
        let scheduler = TranslationScheduler(store: store, translator: translator)
        let id = UUID()
        store.apply(.init(id: id, source: "a", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        scheduler.request(id)
        #expect(await eventually { translator.started.count == 1 })
        store.apply(.init(id: id, source: "a b", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        scheduler.request(id)
        first.open()
        #expect(await eventually { store.caption(id)?.isTranslationCurrent == true })
        #expect(store.caption(id)?.translation == "[ko] a b")
    }

    @Test("번역 실패는 표시만 하고 원문은 유지")
    func translationFailure() async {
        let store = CaptionStore()
        let scheduler = TranslationScheduler(store: store, translator: FakeTranslator(failing: true))
        let id = UUID()
        store.apply(.init(id: id, source: "hi", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        scheduler.request(id)
        #expect(await eventually {
            if case .failed = store.caption(id)?.translationStatus { return true } else { return false }
        })
        #expect(store.caption(id)?.source == "hi")
    }
}
