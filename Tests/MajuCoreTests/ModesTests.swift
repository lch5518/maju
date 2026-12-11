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
}
