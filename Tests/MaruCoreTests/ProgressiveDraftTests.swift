import Foundation
@testable import MaruCore
import Testing

/// 진행형 번역 계획(순수 값) — 확정·무효화·조합 규칙.
@Suite("진행형 번역 계획")
struct ProgressiveDraftTests {
    /// 번역 작업을 "[ko] 원문" 으로 곧바로 끝내고 다음 작업이 없을 때까지 돕니다. 번역한 원문을 돌려줍니다.
    @discardableResult
    func drain(_ d: inout ProgressiveDraft, seq: inout Int) -> [String] {
        var done: [String] = []
        d.resolveFromCache { seq += 1; return seq }
        while let job = d.nextJob() {
            d.started(job)
            seq += 1
            d.complete(job, translation: "<\(job.text)>", seq: seq)
            done.append(job.text)
            d.resolveFromCache { seq += 1; return seq }
        }
        return done
    }

    @Test("두 가설에서 같은 앞 문장은 확정해 다시 쓰고, 바로 앞 절을 문맥으로 꼬리만 다시 번역 (겹침 없음)")
    func stableSentenceReused() {
        var d = ProgressiveDraft()
        var seq = 0
        d.observe(source: "Good morning everyone.", language: "en")
        #expect(d.units.isEmpty)
        #expect(drain(&d, seq: &seq) == ["Good morning everyone."])
        // 끝의 마침표는 경계가 아님 (Whisper 중간 결과는 끝에 마침표를 자주 찍음)
        d.observe(source: "Good morning everyone. Thanks for", language: "en")
        #expect(d.units.map(\.text) == ["Good morning everyone."])
        // 확정 단위가 하나뿐이고 짧으면 그 단위를 문맥으로 꼬리와 함께 번역
        #expect(drain(&d, seq: &seq) == ["Good morning everyone. Thanks for"])
        d.observe(source: "Good morning everyone. Thanks for joining the call.", language: "en")
        #expect(drain(&d, seq: &seq) == ["Good morning everyone. Thanks for joining the call."])
        d.observe(source: "Good morning everyone. Thanks for joining the call. We start", language: "en")
        #expect(d.units.map(\.text) == ["Good morning everyone.", "Thanks for joining the call."])
        // 첫 단위는 기억한 번역을 다시 쓰고(번역 호출 없음), 둘째 단위를 문맥으로 꼬리만
        #expect(drain(&d, seq: &seq) == ["Thanks for joining the call. We start"])
        #expect(d.composition()?.text == "<Good morning everyone.> <Thanks for joining the call. We start>")
    }

    @Test("마지막 가설 끝의 마침표·쉼표는 확정하지 않음, 낱말이 더 와야 확정")
    func trailingPunctuationNotABoundary() {
        var d = ProgressiveDraft()
        d.observe(source: "We will keep the local engine.", language: "en")
        d.observe(source: "We will keep the local engine.", language: "en")
        #expect(d.units.isEmpty)
        d.observe(source: "We will keep the local engine as", language: "en")
        #expect(d.units.isEmpty)
    }

    @Test("날짜·숫자를 가르는 쉼표에서 나누지 않음 (Thursday, March 15th, at 10)")
    func dateCommaGuard() {
        var d = ProgressiveDraft()
        let s = "Can we move the Maru demo to Thursday, March 15th, at 10 a.m. please, and"
        d.observe(source: s, language: "en")
        d.observe(source: s + " then", language: "en")
        d.observe(source: s + " then call", language: "en")
        #expect(!d.units.map(\.text).contains { $0.hasSuffix("Thursday,") || $0.hasSuffix("15th,") })
    }

    @Test("숫자·부정이 든 단위는 세 가설 동안 같아야 확정 (늦은 부정·15/50 고정 방지)")
    func riskyUnitNeedsThreeHypotheses() {
        var d = ProgressiveDraft()
        d.observe(source: "Please ship fifteen units now. We", language: "en")
        d.observe(source: "Please ship fifteen units now. We only", language: "en")
        #expect(d.units.isEmpty)   // 두 가설뿐: 숫자가 든 문장은 아직
        // ASR 이 앞 문장을 고침: 부정과 숫자 둘 다
        d.observe(source: "Please don't ship fifty units now. We only need", language: "en")
        #expect(d.units.isEmpty)
        d.observe(source: "Please don't ship fifty units now. We only need fifteen", language: "en")
        #expect(d.units.isEmpty)
        d.observe(source: "Please don't ship fifty units now. We only need fifteen after", language: "en")
        #expect(d.units.map(\.text) == ["Please don't ship fifty units now."])
    }

    @Test("숫자 없는 단위는 두 가설이면 확정")
    func plainUnitTwoHypotheses() {
        var d = ProgressiveDraft()
        d.observe(source: "Thanks for joining. We", language: "en")
        d.observe(source: "Thanks for joining. We will", language: "en")
        #expect(d.units.map(\.text) == ["Thanks for joining."])
    }

    @Test("ASR 이 확정된 앞 절을 고치면 그 절부터 버리고, 남은 꼬리에 겹치지 않게 다시 조합")
    func revisionInvalidates() {
        var d = ProgressiveDraft()
        var seq = 0
        for h in ["Good morning everyone. Thanks for", "Good morning everyone. Thanks for joining.",
                  "Good morning everyone. Thanks for joining. We", "Good morning everyone. Thanks for joining. We start"] {
            d.observe(source: h, language: "en")
            drain(&d, seq: &seq)
        }
        #expect(d.units.map(\.text) == ["Good morning everyone.", "Thanks for joining."])
        let before = d.composition()
        #expect(before?.text == "<Good morning everyone.> <Thanks for joining. We start>")
        // 둘째 문장만 고침 → 첫 문장은 유지, 둘째부터 버림
        d.observe(source: "Good morning everyone. Thanks for coming. We will start", language: "en")
        #expect(d.units.map(\.text) == ["Good morning everyone."])
        #expect(d.invalidations == 1)
        #expect(d.tails.keys.allSatisfy { $0 <= 1 })
        let jobs = drain(&d, seq: &seq)
        #expect(jobs == ["Good morning everyone. Thanks for coming. We will start"])
        let after = d.composition()
        #expect(after?.text == "<Good morning everyone. Thanks for coming. We will start>")
        #expect(after!.seq > before!.seq)
    }

    @Test("빠른 교정이 절 경계를 넘나들어도 중복 없는 조합만 (쉼표↔마침표, 경계 이동)")
    func rapidRevisionsAcrossBoundaries() {
        var d = ProgressiveDraft()
        var seq = 0
        let hyps = [
            "First the review moved, so we wait",
            "First, the review moved, so we wait for",
            "First, the review moved. So we wait for Daniel",
            "First, the review was moved. So we wait for Daniel and",
            "First, the review was moved, so we wait for Daniel and Yuna",
            "First, the review was moved, so we will wait for Daniel and Yuna to",
        ]
        for h in hyps {
            d.observe(source: h, language: "en")
            drain(&d, seq: &seq)
            let comp = d.composition()!.text
            // 조합된 원문 조각이 지금 가설 낱말을 두 번 덮지 않음
            let pieces = comp.split(separator: ">").map { $0.replacingOccurrences(of: "<", with: "").trimmingCharacters(in: .whitespaces) }
            let words = pieces.joined(separator: " ").split(separator: " ")
            #expect(words.count == h.split(separator: " ").count, "\(comp) vs \(h)")
        }
    }

    @Test("언어가 바뀌면 (자동 감지) 모든 단위·꼬리 번역을 버림")
    func languageChangeResets() {
        var d = ProgressiveDraft()
        var seq = 0
        d.observe(source: "Thanks for joining. We", language: "en")
        d.observe(source: "Thanks for joining. We will", language: "en")
        drain(&d, seq: &seq)
        #expect(!d.units.isEmpty)
        let epoch = d.epoch
        d.observe(source: "Thanks for joining. We will", language: "ko")
        #expect(d.units.isEmpty && d.tails.isEmpty && d.epoch == epoch + 1)
        #expect(d.composition() == nil)
        // 이전 방향의 꼬리 작업 결과는 받지 않음
        let accepted = d.complete(.tail(epoch: epoch, count: 0, anchor: 0, text: "x"), translation: "y", seq: 99)
        #expect(!accepted)
    }

    @Test("문장부호 없이 길어지는 영어: but/so 앞에서 확정 (미리보기 전용)")
    func connectiveEnglish() {
        var d = ProgressiveDraft()
        let words = "we tested the local turbo model on the new build yesterday afternoon in the office but the captions were slow and we need".split(separator: " ")
        for n in 4...words.count {
            d.observe(source: words.prefix(n).joined(separator: " "), language: "en")
        }
        #expect(d.units.first?.text == "we tested the local turbo model on the new build yesterday afternoon in the office")
    }

    @Test("문장부호 없이 길어지는 한국어: -는데/-지만 뒤에서 확정")
    func connectiveKorean() {
        var d = ProgressiveDraft()
        let words = "다니엘이 제미니 위스퍼 빌드를 수정하고 있는데 아직 준비되지 않았다고 했고 유나는 로컬 모델로".split(separator: " ")
        for n in 3...words.count {
            d.observe(source: words.prefix(n).joined(separator: " "), language: "ko")
        }
        #expect(d.units.first?.text == "다니엘이 제미니 위스퍼 빌드를 수정하고 있는데")
    }

    @Test("문장부호도 연결어도 없는 아주 긴 꼬리: 안정된 낱말 경계에서 임시로 나눔 (숫자·관사 옆 제외)")
    func forcedSplitForRunOn() {
        var d = ProgressiveDraft()
        let words = ("the quick review of the overlay window layout and the caption colours on the large office display " +
                     "with the team members from the design group looking at every small detail of the text rendering " +
                     "together with the product owner").split(separator: " ")
        for n in 4...words.count {
            d.observe(source: words.prefix(n).joined(separator: " "), language: "en")
        }
        #expect(!d.units.isEmpty)
        for u in d.units {
            #expect(u.raw.count >= ProgressiveDraft.Configuration().forcedUnitTokensEN)
            #expect(!ProgressiveDraft.isGlue(u.norm.last!, korean: false))
        }
        // 꼬리는 남아 있음 (아직 바뀌는 끝부분)
        #expect(!d.tailText.isEmpty)
    }

    @Test("한국어 수사 판별: 수사+단위·조사만 숫자")
    func koreanNumerals() {
        for n in ["열다섯", "열다섯개는", "쉰", "쉰개만", "이천", "삼월", "십오일", "15일"] {
            #expect(ProgressiveDraft.isNumberish(n, korean: true), "\(n)")
        }
        for n in ["만나서", "열심히", "천천히", "사람", "이제", "오리온", "마루", "네", "이"] {
            #expect(!ProgressiveDraft.isNumberish(n, korean: true), "\(n)")
        }
        #expect(ProgressiveDraft.isNegation("마세요", korean: true))
        #expect(ProgressiveDraft.isNegation("않았다고", korean: true))
        #expect(!ProgressiveDraft.isNegation("마루", korean: true))
        #expect(!ProgressiveDraft.isNegation("안녕하세요", korean: true))
    }

    @Test("한국어 늦은 부정: '보내' 로 끝난 꼬리는 확정하지 않고, 부정이 오면 꼬리 번역이 바뀜")
    func koreanLateNegationStaysInTail() {
        var d = ProgressiveDraft()
        var seq = 0
        d.observe(source: "검토가 끝나기 전에는 시제품 열다섯 개는 보내", language: "ko")
        drain(&d, seq: &seq)
        d.observe(source: "검토가 끝나기 전에는 시제품 열다섯 개는 보내지", language: "ko")
        drain(&d, seq: &seq)
        #expect(d.units.isEmpty)
        d.observe(source: "검토가 끝나기 전에는 시제품 열다섯 개는 보내지 마세요.", language: "ko")
        drain(&d, seq: &seq)
        #expect(d.composition()?.text == "<검토가 끝나기 전에는 시제품 열다섯 개는 보내지 마세요.>")
    }

    @Test("꼬리 끝의 '-지'·조동사·숫자는 다음 낱말이 올 때까지 미리보기에서 뺌 (늦은 부정·흔들리는 숫자)")
    func pendingTailTokens() {
        var d = ProgressiveDraft()
        d.observe(source: "아직 열다섯 개는 보내지", language: "ko")
        #expect(d.previewTailText == "아직 열다섯 개는")
        d.observe(source: "아직 열다섯 개는 보내지 마세요", language: "ko")
        #expect(d.previewTailText == "아직 열다섯 개는 보내지 마세요")
        var e = ProgressiveDraft()
        e.observe(source: "We only need fifteen", language: "en")
        #expect(e.previewTailText == "We only need")
        e.observe(source: "We should", language: "en")
        #expect(e.previewTailText == "We")
        e.observe(source: "Yes, I do.", language: "en")
        #expect(e.previewTailText == "Yes, I do.")
        e.observe(source: "We need fifty units", language: "en")
        #expect(e.previewTailText == "We need fifty units")
    }

    @Test("번역 요청 전에 쌓인 확정 단위는 하나로 합치고, 보일 조합이 없으면 한 번에 따라잡기 (Live 미리보기 시작)")
    func mergeAndCatchUp() {
        var d = ProgressiveDraft()
        var seq = 0
        let sentences = ["Thanks for joining the planning call today.", "We start with the review of the build.",
                         "Daniel is here with the latest numbers.", "Yuna joins later from the other office.",
                         "Let us begin with the main topic."]
        d.mergesPendingUnits = true   // 미리보기가 돌기 전 (Live 마감 전)
        var text = ""
        for s in sentences {
            text += (text.isEmpty ? "" : " ") + s
            d.observe(source: text + " And", language: "en")
            d.observe(source: text + " And so", language: "en")
        }
        // 미리보기 전(번역 요청 없음): 확정된 문장들이 한 단위로 합쳐짐
        #expect(d.units.count == 1)
        #expect(d.units[0].text == sentences.joined(separator: " "))
        // 첫 작업: 처음부터 끝까지 한 번에 (단위 0 부터의 꼬리)
        let first = d.nextJob()
        #expect(first == .tail(epoch: d.epoch, count: 0, anchor: 0, text: text + " And so"))
        d.started(first!)
        seq += 1
        d.complete(first!, translation: "<all>", seq: seq)
        #expect(d.composition()?.text == "<all>")
        // 그다음 합친 단위 하나, 그다음 꼬리
        let second = d.nextJob()
        #expect(second == .unit(id: d.units[0].id, text: d.units[0].text))
        d.started(second!)
        seq += 1
        d.complete(second!, translation: "<units>", seq: seq)
        #expect(d.nextJob() == .tail(epoch: d.epoch, count: 1, anchor: d.units[0].id, text: "And so"))
        #expect(drain(&d, seq: &seq) == ["And so"])
        #expect(d.composition()?.text == "<units> <And so>")
    }

    @Test("확정 단위 번역이 없으면 그 뒤 꼬리를 이어 붙이지 않음 (겹침·누락 없는 조합만)")
    func compositionNeedsContiguousUnits() {
        var d = ProgressiveDraft()
        var seq = 0
        d.observe(source: "Thanks for joining. We", language: "en")
        if let job = d.nextJob() { seq += 1; d.complete(job, translation: "T0", seq: seq) } // "Thanks for joining. We"
        d.observe(source: "Thanks for joining. We start", language: "en")
        #expect(d.units.count == 1)
        // 단위 0 번역 없이 단위 1 기준 꼬리만 끝났을 때: 그 꼬리는 쓰지 않고 이전 조합(T0) 그대로
        seq += 1
        d.complete(.tail(epoch: d.epoch, count: 1, anchor: d.units[0].id, text: "We start"), translation: "TX", seq: seq)
        #expect(d.composition()?.text == "T0")
    }

    @Test("바로 앞 확정 단위가 길면 문맥 없이 꼬리만 (꼬리 번역이 커지지 않음)")
    func longContextUnitSkipped() {
        var d = ProgressiveDraft()
        var seq = 0
        let long = "Second, please do not ship the prototype units to the customer until the review is done and the whole team has signed off on it this week."
        d.observe(source: long + " After", language: "en")
        d.observe(source: long + " After that", language: "en")
        d.observe(source: long + " After that we", language: "en")
        #expect(d.units.count == 1 && d.units[0].raw.count > 24)
        #expect(d.tailAnchor == 1)
        let jobs = drain(&d, seq: &seq)
        #expect(jobs.last == "After that we")
    }
}
