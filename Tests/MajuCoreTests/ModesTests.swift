import Foundation
import MajuCore
import Testing

@Suite("네트워크 범위와 방향")
struct ModesTests {
    @Test("② 문구는 요구 사항과 정확히 일치")
    func scopeTwoExactText() {
        #expect(NetworkScope.localWithDecision.detail == "음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송")
    }

    @Test("처리 엔진 × 교정 토글 = 네 가지 범위, 모두 라벨이 있음")
    func fourScopes() {
        #expect(NetworkScope(mode: .local, decision: false) == .localOnly)
        #expect(NetworkScope(mode: .local, decision: true) == .localWithDecision)
        #expect(NetworkScope(mode: .live, decision: false) == .live)
        #expect(NetworkScope(mode: .live, decision: true) == .liveWithDecision)
        #expect(Set(NetworkScope.allCases.map(\.badge)) == ["①", "②", "③", "④"])
        #expect(Set(NetworkScope.allCases.map(\.title)).count == 4)
        #expect(Set(NetworkScope.allCases.map(\.detail)).count == 4)
        for s in NetworkScope.allCases {
            #expect(!s.title.isEmpty && !s.detail.isEmpty)
            #expect(NetworkScope(mode: s.mode, decision: s.decision) == s)
        }
    }

    @Test("로컬 전용은 키도 전송도 없음")
    func localNeedsNoKey() {
        #expect(!NetworkScope.localOnly.needsKey)
        #expect(!NetworkScope.localOnly.sendsAnything)
        #expect(NetworkScope.localWithDecision.sendsText && !NetworkScope.localWithDecision.sendsAudio)
        #expect(NetworkScope.live.sendsAudio && !NetworkScope.live.sendsText)
        #expect(NetworkScope.liveWithDecision.sendsAudio && NetworkScope.liveWithDecision.sendsText)
    }

    @Test("방향: 자동은 nil, 고정은 en/ko")
    func directions() {
        #expect(Direction.auto.sourceLanguage == nil)
        #expect(Direction.enToKo.sourceLanguage == "en")
        #expect(Direction.koToEn.sourceLanguage == "ko")
        #expect(Lang.target(for: "en") == "ko")
        #expect(Lang.target(for: "ko") == "en")
    }

    @Test("언어 정규화: 엔진 보고 en/ko 우선, 없으면 고정 방향, 그다음 한글 감지")
    func normalize() {
        #expect(Lang.normalize(reported: "en", text: "안녕", fixed: "ko") == "en")
        #expect(Lang.normalize(reported: nil, text: "hello", fixed: "ko") == "ko")
        #expect(Lang.normalize(reported: "ja", text: "hello", fixed: "ko") == "ko")
        #expect(Lang.normalize(reported: "ko-KR", text: "hi", fixed: nil) == "ko")
        #expect(Lang.normalize(reported: "en-US", text: "안녕", fixed: nil) == "en")
        #expect(Lang.normalize(reported: "ja", text: "안녕하세요", fixed: nil) == "ko")
        #expect(Lang.normalize(reported: nil, text: "hello", fixed: nil) == "en")
    }

    @Test("표시 언어 결정: 시스템 설정 따름은 한국어/영어 우선순위를 따르고 그 외는 영어")
    func appLanguageResolution() {
        #expect(AppLanguageSetting.ko.resolved(preferredLanguages: ["en-US"]) == .ko)
        #expect(AppLanguageSetting.en.resolved(preferredLanguages: ["ko-KR"]) == .en)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: ["ko-KR", "en-US"]) == .ko)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: ["ko-QA", "en-QA"]) == .ko)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: ["en-US", "ko-KR"]) == .en)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: ["ja-JP", "ko-KR"]) == .ko)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: ["ja-JP", "en-GB"]) == .en)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: ["fr-FR"]) == .en)
        #expect(AppLanguageSetting.system.resolved(preferredLanguages: []) == .en)
    }

    @Test("영어 표시 문구: 범위·방향·처리 엔진·언어 이름이 영어로 제공됨")
    func englishCoreStrings() {
        #expect(Lang.displayName("en", lang: .en) == "English")
        #expect(Lang.displayName("ko", lang: .en) == "Korean")
        #expect(Direction.auto.label(in: .en) == "Auto-detect")
        #expect(Direction.enToKo.label(in: .en) == "English → Korean")
        #expect(Direction.koToEn.label(in: .en) == "Korean → English")
        #expect(ProcessingMode.local.label(in: .en) == "Local (This Mac)")
        #expect(NetworkScope.localOnly.title(in: .en) == "Fully Local")
        #expect(NetworkScope.localWithDecision.title(in: .en) == "Local + Gemini Correction")
        #expect(NetworkScope.localWithDecision.detail(in: .en).contains("Google"))
        #expect(Set(NetworkScope.allCases.map { $0.title(in: .en) }).count == 4)
        #expect(Set(NetworkScope.allCases.map { $0.detail(in: .en) }).count == 4)
    }

    @Test("언어 쌍: 모든 25개 언어 이름(한/영), 모델 지원 범위 클램핑, 방향 소스/타깃 매핑")
    func multilingualPairs() {
        #expect(Lang.allSupported.count == 25)
        for code in Lang.allSupported {
            #expect(!Lang.displayName(code, lang: .ko).isEmpty)
            #expect(!Lang.displayName(code, lang: .en).isEmpty)
            #expect(!Lang.nativeName(code).isEmpty)
            #expect(Lang.canonical(code) == code)
        }
        #expect(Lang.canonical("nb-NO") == "no")
        #expect(Lang.canonical("zh-Hans") == "zh")

        let jaKo = LanguagePair(first: "ja", second: "ko")
        #expect(Direction.auto.sourceLanguage(in: jaKo) == nil)
        #expect(Direction.enToKo.sourceLanguage(in: jaKo) == "ja")
        #expect(Direction.koToEn.sourceLanguage(in: jaKo) == "ko")
        #expect(Direction.enToKo.label(in: .ko, pair: jaKo) == "일본어 → 한국어")
        #expect(Direction.koToEn.label(in: .en, pair: jaKo) == "Korean → Japanese")
        #expect(Lang.normalize(reported: "ja-JP", text: "こんにちは", fixed: nil, pair: jaKo) == "ja")

        // Cohere 미지원 언어(ru)는 지원하는 언어 목록으로 안전하게 보정됨 (지원되는 쪽 ko 유지)
        let cohere13 = ["en", "ko", "ja", "zh", "es", "fr", "de", "it", "pt", "nl", "pl", "ar", "vi"]
        let ruKo = LanguagePair(first: "ru", second: "ko")
        let clamped = ruKo.clamped(to: cohere13)
        #expect(clamped == LanguagePair(first: "en", second: "ko"))

        // 같은 언어로 생성 시 자동으로 서로 다른 두 언어 보장
        let same = LanguagePair(first: "ja", second: "ja")
        #expect(same.first != same.second)
    }

    @Test("CaptionStore: 언어 쌍을 바꿔도 기존 자막의 targetLanguage 가 유지됨")
    @MainActor
    func captionStorePreservesTargetLanguage() {
        let store = CaptionStore()
        let jaKo = LanguagePair(first: "ja", second: "ko")
        let id = UUID()
        store.apply(.init(id: id, source: "こんにちは", language: "ja", isFinal: true),
                    engine: .local, fixedLanguage: nil, pair: jaKo)
        let cap = store.caption(id)!
        #expect(cap.sourceLanguage == "ja")
        #expect(cap.targetLanguage == "ko")
    }
}
