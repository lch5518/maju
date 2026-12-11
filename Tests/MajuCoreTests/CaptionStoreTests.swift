import Foundation
import MajuCore
import Testing

@Suite("자막 저장소: 안정 UUID·버전 관리")
@MainActor
struct CaptionStoreTests {
    let id = UUID()

    @Test("지정한 자막만 지우기: 나머지 자막의 내용·순서·버전과 이후 갱신은 그대로")
    func removeOnlyGivenIDs() {
        let store = CaptionStore()
        let a = UUID(), b = UUID(), c = UUID()
        for (x, text) in [(a, "one."), (b, "two."), (c, "three")] {
            store.apply(.init(id: x, source: text, language: "en", isFinal: x != c), engine: .local, fixedLanguage: nil)
        }
        store.applyTranslation(id: b, revision: 1, text: "둘.")
        store.remove(ids: [a])
        #expect(store.captions.map(\.id) == [b, c])
        #expect(store.caption(a) == nil)
        #expect(store.caption(b)?.translation == "둘.")
        // 남은 자막은 계속 같은 UUID 로 갱신됩니다 (색인이 다시 만들어짐).
        store.apply(.init(id: c, source: "three!", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        #expect(store.caption(c)?.isFinal == true)
        #expect(store.caption(c)?.source == "three!")
        store.remove(ids: [UUID()])
        #expect(store.captions.count == 2)
    }

    @Test("같은 UUID 중간 → 최종은 한 자막을 갱신")
    func interimThenFinal() {
        let store = CaptionStore()
        let r1 = store.apply(.init(id: id, source: "hello", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        #expect(r1.outcome == .created && r1.needsTranslation)
        let r2 = store.apply(.init(id: id, source: "hello world", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        #expect(r2.outcome == .updated && r2.sourceChanged)
        let r3 = store.apply(.init(id: id, source: "hello world.", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        #expect(r3.becameFinal)
        #expect(store.captions.count == 1)
        #expect(store.captions[0].source == "hello world.")
        #expect(store.captions[0].revision == 3)
        #expect(store.captions[0].isFinal)
    }

    @Test("최종 뒤 늦게 온 중간 결과는 무시")
    func lateInterimIgnored() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "final text", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        let r = store.apply(.init(id: id, source: "final", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        #expect(r.outcome == .ignored)
        #expect(store.captions[0].source == "final text")
    }

    @Test("오래된 번역 결과는 새 결과를 덮어쓰지 않음")
    func versionedTranslation() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "a", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        store.apply(.init(id: id, source: "a b", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        #expect(store.applyTranslation(id: id, revision: 2, text: "가 나"))
        #expect(!store.applyTranslation(id: id, revision: 1, text: "가"))
        #expect(store.caption(id)?.translation == "가 나")
        #expect(store.caption(id)?.isTranslationCurrent == true)
        // 미래 버전은 거부
        #expect(!store.applyTranslation(id: id, revision: 9, text: "x"))
    }

    @Test("교정은 기대 버전이 맞을 때만 원문+번역을 한 번에 적용")
    func atomicCorrection() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "쿠버네티스 좋아요", language: "ko", isFinal: true), engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: id, revision: 1, text: "I like Cubernetis")
        let rec = UUID()
        #expect(!store.applyCorrection(id: id, expectedRevision: 0, source: "x", segments: [], records: [], translation: "y"))
        #expect(store.caption(id)?.source == "쿠버네티스 좋아요")
        #expect(store.applyCorrection(id: id, expectedRevision: 1, source: "Kubernetes 좋아요",
                                      segments: [.corrected("Kubernetes", recordID: rec), .text(" 좋아요")],
                                      records: [], translation: "I like Kubernetes"))
        let c = store.caption(id)!
        #expect(c.source == "Kubernetes 좋아요" && c.translation == "I like Kubernetes")
        #expect(c.revision == 2 && c.translatedRevision == 2 && c.correctionState == .applied)
        // 교정 전 버전으로 시작한 번역은 이제 버려짐
        #expect(!store.applyTranslation(id: id, revision: 1, text: "stale"))
    }

    @Test("교정된 Live 자막은 같은 원문의 늦은 Live 번역으로 되돌아가지 않음")
    func liveLateTranslationAfterCorrection() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "마주 회의", translation: "Majoo meeting", language: "ko", isFinal: true),
                    engine: .live, fixedLanguage: nil)
        store.applyCorrection(id: id, expectedRevision: 1, source: "Maju 회의", segments: [], records: [], translation: "Maju meeting")
        let r = store.apply(.init(id: id, source: "마주 회의", translation: "Majoo meeting!", language: "ko", isFinal: true),
                            engine: .live, fixedLanguage: nil)
        #expect(r.outcome == .ignored)
        #expect(store.caption(id)?.translation == "Maju meeting")
    }

    @Test("Live 번역은 업데이트와 함께 적용, 최종 번역이 비면 로컬 보완 요청")
    func liveTranslation() {
        let store = CaptionStore()
        let r1 = store.apply(.init(id: id, source: "hello", translation: "안녕", language: "en", isFinal: false), engine: .live, fixedLanguage: nil)
        #expect(!r1.needsTranslation)
        #expect(store.caption(id)?.translation == "안녕")
        let other = UUID()
        let r2 = store.apply(.init(id: other, source: "bye", translation: "", language: "en", isFinal: true), engine: .live, fixedLanguage: nil)
        #expect(r2.needsTranslation)
    }

    @Test("Live 원문이 바뀌고 번역이 빈 문자열이면 번역 버전을 올리지 않음 → 최종 시 로컬 보완")
    func liveEmptyTranslationKeepsPending() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "hello", translation: "안녕", language: "en", isFinal: false), engine: .live, fixedLanguage: nil)
        let r1 = store.apply(.init(id: id, source: "hello there", translation: "", language: "en", isFinal: false), engine: .live, fixedLanguage: nil)
        #expect(r1.sourceChanged)
        #expect(store.caption(id)?.translatedRevision == 1)
        #expect(store.caption(id)?.isTranslationCurrent == false)
        let r2 = store.apply(.init(id: id, source: "hello there", translation: "", language: "en", isFinal: true), engine: .live, fixedLanguage: nil)
        #expect(r2.becameFinal && r2.needsTranslation)
        #expect(store.applyTranslation(id: id, revision: 2, text: "안녕 거기"))
        #expect(store.caption(id)?.translation == "안녕 거기")
    }

    @Test("최종이 도착한 뒤 늦게 끝난 중간 결과 번역은 최종 자막에 쓰지 않음")
    func staleInterimTranslationRejectedOnFinal() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "a", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        store.apply(.init(id: id, source: "a b", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        #expect(!store.applyTranslation(id: id, revision: 1, text: "가"))
        #expect(store.caption(id)?.translation == "")
        #expect(store.applyTranslation(id: id, revision: 2, text: "가 나"))
        // 중간 결과에는 이전 버전 번역을 임시로 보여 줄 수 있음
        let other = UUID()
        store.apply(.init(id: other, source: "x", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        store.apply(.init(id: other, source: "x y", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        #expect(store.applyTranslation(id: other, revision: 1, text: "엑스"))
        #expect(store.caption(other)?.translationStatus == .pending)
    }

    @Test("엔진이 보고한 발화 언어가 현재 고정 방향보다 우선, 보고가 없을 때만 고정 방향 사용")
    func reportedLanguageWins() {
        let store = CaptionStore()
        store.apply(.init(id: id, source: "hello", language: "en", isFinal: false), engine: .local, fixedLanguage: "ko")
        #expect(store.caption(id)?.sourceLanguage == "en")
        #expect(store.caption(id)?.targetLanguage == "ko")
        let other = UUID()
        store.apply(.init(id: other, source: "hello", language: nil, isFinal: false), engine: .local, fixedLanguage: "en")
        #expect(store.caption(other)?.sourceLanguage == "en")
    }

    @Test("메모리 상한을 넘으면 오래된 자막부터 제거")
    func trims() {
        let store = CaptionStore(limit: 3)
        var ids: [UUID] = []
        for i in 0..<5 {
            let u = UUID(); ids.append(u)
            store.apply(.init(id: u, source: "s\(i)", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        }
        #expect(store.captions.map(\.source) == ["s2", "s3", "s4"])
        #expect(store.caption(ids[0]) == nil)
        #expect(store.caption(ids[4])?.source == "s4")
    }

    @Test("빈 최종 결과는 그 발화의 중간 결과 행을 철회 (이미 최종인 행은 유지)")
    func emptyFinalRetracts() {
        let store = CaptionStore()
        let keep = UUID()
        store.apply(.init(id: keep, source: "kept", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        store.apply(.init(id: id, source: "uh", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        let r = store.apply(.init(id: id, source: "", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        #expect(r.outcome == .removed)
        #expect(store.caption(id) == nil)
        #expect(store.captions.map(\.id) == [keep])
        #expect(!store.applyTranslation(id: id, revision: 1, text: "늦은 번역"))
        #expect(store.apply(.init(id: keep, source: "", language: "en", isFinal: true), engine: .local, fixedLanguage: nil).outcome == .ignored)
        #expect(store.caption(keep)?.source == "kept")
    }

    @Test("빈 원문은 자막을 만들지 않음")
    func emptyIgnored() {
        let store = CaptionStore()
        #expect(store.apply(.init(id: id, source: "  ", language: nil, isFinal: false), engine: .local, fixedLanguage: nil).outcome == .ignored)
        #expect(store.captions.isEmpty)
    }
}
