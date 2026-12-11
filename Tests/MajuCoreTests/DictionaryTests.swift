import Foundation
import MajuCore
import Testing

@Suite("짧은 이름 사전 매칭")
struct DictionaryTests {
    let k8s = DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스", "cube netties"])
    let maju = DictionaryEntry(canonical: "Maju", variants: ["마주"])
    let jisoo = DictionaryEntry(canonical: "지수", variants: ["G-Su", "지쑤"])

    @Test("한국어 조사가 붙은 변형도 일치")
    func koreanParticle() {
        let g = DictionaryMatcher.groups(in: "쿠버네티스를 배포했고 쿠버네티스에서 돌아요", entries: [k8s])
        #expect(g.count == 1)
        #expect(g[0].original == "쿠버네티스")
        #expect(g[0].ranges.count == 2)
        #expect(g[0].candidates == ["Kubernetes"])
    }

    @Test("한글 단어 중간이나 조사가 아닌 이어짐은 일치하지 않음")
    func hangulBoundaries() {
        #expect(DictionaryMatcher.groups(in: "마주타", entries: [maju]).isEmpty)
        #expect(DictionaryMatcher.groups(in: "산마주", entries: [maju]).isEmpty)
        #expect(DictionaryMatcher.groups(in: "마주는 좋아", entries: [maju]).count == 1)
        #expect(DictionaryMatcher.groups(in: "마주, 시작해", entries: [maju]).count == 1)
    }

    @Test("라틴 문자는 단어 경계, 대소문자 무시")
    func latinBoundaries() {
        let e = DictionaryEntry(canonical: "Kube", variants: ["cube"])
        #expect(DictionaryMatcher.groups(in: "the cubes are here", entries: [e]).isEmpty)
        let g = DictionaryMatcher.groups(in: "Cube is great, cube!", entries: [e])
        // "Cube" 와 "cube" 는 대소문자 접기로 같은 그룹 → Decision 1회, 두 곳 모두 교체 대상
        #expect(g.count == 1)
        #expect(g.flatMap(\.ranges).count == 2)
        #expect(DictionaryMatcher.groups(in: "I use cube netties daily", entries: [k8s]).first?.original == "cube netties")
    }

    @Test("이미 표준형이면 후보가 아님")
    func alreadyCanonical() {
        let e = DictionaryEntry(canonical: "Maju", variants: ["maju"])
        #expect(DictionaryMatcher.groups(in: "Maju is here", entries: [e]).isEmpty)
        #expect(DictionaryMatcher.groups(in: "maju is here", entries: [e]).count == 1)
    }

    @Test("같은 변형이 여러 표준형에 속하면 후보를 합침")
    func ambiguousCandidates() {
        let a = DictionaryEntry(canonical: "Jisoo", variants: ["지수"])
        let b = DictionaryEntry(canonical: "Jisu", variants: ["지수"])
        let g = DictionaryMatcher.groups(in: "지수가 왔어요", entries: [a, b])
        #expect(g.count == 1)
        #expect(g[0].candidates == ["Jisoo", "Jisu"])
    }

    @Test("겹치면 더 긴 일치 우선")
    func longestWins() {
        let short = DictionaryEntry(canonical: "Cube", variants: ["cube"])
        let g = DictionaryMatcher.groups(in: "cube netties rocks", entries: [short, k8s])
        #expect(g.count == 1)
        #expect(g[0].candidates == ["Kubernetes"])
    }

    @Test("채택 시 일치한 범위만 교체 (경계 밖 같은 글자는 그대로)")
    func replaceOnlyMatched() {
        let text = "마주는 산마주에 있고 마주를 좋아해"
        let groups = DictionaryMatcher.groups(in: text, entries: [maju])
        #expect(groups.count == 1)
        #expect(groups[0].ranges.count == 2) // "산마주" 는 제외
        let applied = DictionaryMatcher.applying([(groups[0], "Maju")], to: text)
        #expect(applied.source == "Maju는 산마주에 있고 Maju를 좋아해")
        #expect(applied.corrections.count == 1)
        #expect(applied.corrections[0].occurrences == 2)
        #expect(applied.segments.filter { if case .corrected = $0 { true } else { false } }.count == 2)
        #expect(applied.segments.map(\.text).joined() == applied.source)
    }

    @Test("빈 변형·표준형과 같은 변형은 무시")
    func cleaned() {
        let e = DictionaryEntry(canonical: "Maju", variants: ["", " Maju ", "마주", "마주 "])
        #expect(e.cleanedVariants == ["마주"])
        #expect(!DictionaryEntry(canonical: " ", variants: ["a"]).isUsable)
    }

    @Test("Decision 문맥: 후보가 든 현재 문장만, 이전 발화·다른 문장 제외")
    func contextOnlyCurrentSentence() {
        let text = "Yesterday we met MARKER_OTHER at noon. Today 쿠버네티스 cluster was upgraded. Then lunch."
        let g = DictionaryMatcher.groups(in: text, entries: [k8s])
        let ctx = DictionaryMatcher.boundedContext(source: text, focus: g[0].ranges.first)
        #expect(ctx.contains("쿠버네티스"))
        #expect(!ctx.contains("MARKER_OTHER"))
        #expect(!ctx.contains("lunch"))
    }

    @Test("Decision 문맥은 생략 기호까지 포함해 상한 이내, 후보 중심")
    func contextBounded() {
        let long = String(repeating: "아주 긴 문장의 앞부분 ", count: 30) + "쿠버네티스" + String(repeating: " 그리고 뒷부분이 계속됩니다", count: 30)
        let g = DictionaryMatcher.groups(in: long, entries: [k8s])
        for limit in [20, 60, DecisionLimits.maxContextCharacters] {
            let ctx = DictionaryMatcher.boundedContext(source: long, focus: g[0].ranges.first, limit: limit)
            #expect(ctx.count <= limit)
            #expect(ctx.contains("쿠버네티스"))
            #expect(ctx.hasPrefix("…") && ctx.hasSuffix("…"))
        }
    }
}
