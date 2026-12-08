import Foundation

/// 한 자막 행의 진행형(점진) 번역 계획. 순수 값이며 비동기 작업은 `TranslationScheduler` 가 합니다.
///
/// - 원문 가설을 낱말(공백 단위)로 나누고, 앞에서부터 **절·문장 단위(unit)** 로 확정합니다.
///   확정 조건: 경계까지의 낱말이 직전 가설과 지금 가설에서 같고(숫자·부정·날짜가 든 단위는 그 전 가설까지 셋 모두),
///   경계 뒤에 낱말이 더 들어왔으며, 숫자·날짜·부정을 가르는 자리가 아니어야 합니다.
/// - 확정된 단위는 한 번만 번역해 다시 쓰고, 그 뒤의 바뀌는 꼬리(tail)만 다시 번역합니다.
/// - 문장부호가 없어도 꼬리가 길어지면 절 연결 낱말(but/so/because, -는데/-지만 …)에서 확정할 수 있고,
///   그것도 없으면 아주 긴 꼬리에 한해 안정된 낱말 경계에서 잠시 나눕니다. 어느 쪽이든 **미리보기 전용**입니다:
///   최종 결과는 언제나 발화 전체를 다시 번역하므로 영구적으로 나뉘지 않습니다.
/// - 가설이 앞 단위를 고치면(정규화한 낱말이 달라지면) 그 단위부터 뒤를 모두 버립니다. 언어가 바뀌면 전부 버립니다.
/// - 화면 문장은 서로 겹치지 않는 조합만 만듭니다: 확정 단위 0..<k 의 번역 + 그 k 에 이어 붙는 꼬리 번역.
struct ProgressiveDraft {
    struct Configuration: Sendable, Equatable {
        /// 쉼표·세미콜론 경계에서 확정할 최소 낱말 수.
        var minClauseTokensEN = 3
        var minClauseTokensKO = 2
        /// 문장부호 없는 절 연결 경계는 꼬리가 이만큼 길 때만 씁니다.
        var connectiveTailTokensEN = 14
        var connectiveTailTokensKO = 8
        var minConnectiveUnitEN = 4
        var minConnectiveUnitKO = 3
        /// 문장부호도 절 연결도 없는 아주 긴 꼬리: 안정된 낱말 경계에서 미리보기용으로 나눕니다.
        var forcedTailTokensEN = 26
        var forcedTailTokensKO = 16
        var forcedUnitTokensEN = 14
        var forcedUnitTokensKO = 9
        /// 같은 행 안의 정확한 원문 → 번역 기억 (상한).
        var cacheLimit = 48
        /// 아직 번역을 요청하지 않은 단위에 이어 확정된 단위를 합칠 때의 상한 (낱말).
        var maxMergedUnitTokens = 80
        /// 꼬리를 번역할 때 문맥으로 함께 보낼 바로 앞 확정 단위의 상한 (낱말). 넘으면 문맥 없이 꼬리만.
        var contextUnitTokensEN = 24
        var contextUnitTokensKO = 14
    }

    enum Job: Equatable {
        /// 확정된 단위 하나를 번역.
        case unit(id: Int, text: String)
        /// 확정 단위 `count` 개 뒤의 꼬리를 번역. `anchor` 는 그 앞 단위의 id (없으면 0).
        case tail(epoch: Int, count: Int, anchor: Int, text: String)

        var text: String {
            switch self {
            case .unit(_, let t), .tail(_, _, _, let t): t
            }
        }
    }

    struct Unit: Equatable {
        let id: Int
        let raw: [String]
        let norm: [String]
        var translation: String?
        var seq = 0
        /// 번역 작업을 이미 내줬는지. 아직이면 뒤이어 확정된 단위를 여기에 합쳐 작업 수를 줄입니다.
        var requested = false
        var text: String { raw.joined(separator: " ") }
    }

    struct Tail: Equatable {
        let anchor: Int
        let source: String
        let translation: String
        let seq: Int
    }

    struct Composition: Equatable {
        let text: String
        /// 조합에 쓴 가장 새 결과의 순번. 화면에 보인 것보다 클 때만 바꿉니다.
        let seq: Int
        /// 조합에 쓴 확정 단위 수.
        let units: Int
    }

    let configuration: Configuration
    private(set) var language: String?
    private(set) var units: [Unit] = []
    private(set) var tails: [Int: Tail] = [:]
    private(set) var epoch = 0
    /// 지금 가설의 낱말 (원형 / 정규화).
    private(set) var raw: [String] = []
    private(set) var norm: [String] = []
    /// 직전 가설 둘 (정규화, 최근 것이 끝).
    private var history: [[String]] = []
    private var nextUnitID = 1
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    /// 진단용.
    private(set) var invalidations = 0
    private(set) var resets = 0
    /// 아직 번역을 요청하지 않은 직전 단위에 새로 확정된 단위를 합쳐도 되는지. 미리보기가 돌지 않는 동안(Live 마감 전,
    /// Live 번역이 이기는 동안)만 켭니다 — 미리보기를 시작하면 쌓인 확정 단위를 한두 작업으로 따라잡습니다.
    var mergesPendingUnits = false

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    var committedTokenCount: Int { units.reduce(0) { $0 + $1.raw.count } }
    var tailText: String { raw.dropFirst(committedTokenCount).joined(separator: " ") }

    /// 미리보기로 번역할 꼬리: 맨 끝에서 부정·숫자가 바로 뒤따를 수 있는 낱말(최대 둘)은 다음 낱말이 올 때까지 뺍니다.
    /// 예) "열다섯 개는 보내지" → "열다섯 개는" (다음이 "마세요"면 뜻이 뒤집힘), "We should" → "We",
    ///     "We only need fifteen" → "We only need" (끝 낱말 fifteen/fifty 는 아직 흔들림).
    var previewTailText: String { previewText(from: committedTokenCount) }

    func previewText(from start: Int) -> String {
        var tokens = Array(raw.dropFirst(start))
        var trimmed = 0
        while trimmed < 2, let last = tokens.last, Self.isPending(last, korean: isKorean) {
            tokens.removeLast()
            trimmed += 1
        }
        return tokens.joined(separator: " ")
    }

    // MARK: - 가설 관찰

    /// 새 원문 가설을 반영합니다. 바뀐 것이 없으면 false.
    @discardableResult
    mutating func observe(source: String, language: String) -> Bool {
        let tokens = Self.tokenize(source)
        let normalized = tokens.map(Self.normalize)
        if language != self.language {
            if self.language != nil { resets += 1 }
            self.language = language
            units.removeAll()
            tails.removeAll()
            history.removeAll()
            cache.removeAll()
            cacheOrder.removeAll()
            raw = []
            norm = []
            epoch += 1
        } else if tokens == raw {
            return false
        }
        if !norm.isEmpty, norm != history.last { history.append(norm) }
        if history.count > 2 { history.removeFirst(history.count - 2) }
        raw = tokens
        norm = normalized
        invalidate()
        commit()
        return true
    }

    /// 앞 단위가 지금 가설과 어긋나면 그 단위부터 뒤를 버립니다.
    private mutating func invalidate() {
        var offset = 0
        for (i, unit) in units.enumerated() {
            let end = offset + unit.norm.count
            if end > norm.count || Array(norm[offset..<end]) != unit.norm {
                invalidations += 1
                units.removeSubrange(i...)
                tails = tails.filter { $0.key <= i }
                return
            }
            offset = end
        }
    }

    private var isKorean: Bool { language == Lang.korean }

    /// 확정할 수 있는 경계를 앞에서부터 차례로 확정합니다.
    private mutating func commit() {
        guard let previous = history.last else { return }
        let older = history.count >= 2 ? history[history.count - 2] : nil
        while true {
            let start = committedTokenCount
            guard start < raw.count, let end = nextBoundary(from: start, previous: previous, older: older) else { return }
            var tokens = Array(raw[start...end]), normalized = Array(norm[start...end])
            // 앞 단위가 아직 번역 요청 전이면 합칩니다 (Live 미리보기 전처럼 번역 없이 쌓인 확정 단위를 한 작업으로).
            if mergesPendingUnits, let last = units.last, last.translation == nil, !last.requested,
               last.raw.count + tokens.count <= configuration.maxMergedUnitTokens {
                units.removeLast()
                tails[units.count + 1] = nil
                tokens = last.raw + tokens
                normalized = last.norm + normalized
            }
            let unit = Unit(id: nextUnitID, raw: tokens, norm: normalized)
            nextUnitID += 1
            units.append(unit)
        }
    }

    /// 스케줄러가 작업을 시작했음을 알립니다.
    mutating func started(_ job: Job) {
        if case .unit(let id, _) = job, let i = units.firstIndex(where: { $0.id == id }) {
            units[i].requested = true
        }
    }

    private func stable(_ range: ClosedRange<Int>, in hypothesis: [String]?) -> Bool {
        guard let hypothesis, hypothesis.count > range.upperBound else { return false }
        return Array(hypothesis[0...range.upperBound]) == Array(norm[0...range.upperBound])
    }

    private func nextBoundary(from start: Int, previous: [String], older: [String]?) -> Int? {
        let tail = raw.count - start
        let minClause = isKorean ? configuration.minClauseTokensKO : configuration.minClauseTokensEN
        let connectiveTail = isKorean ? configuration.connectiveTailTokensKO : configuration.connectiveTailTokensEN
        let minConnective = isKorean ? configuration.minConnectiveUnitKO : configuration.minConnectiveUnitEN
        var candidate: Int?
        for i in start..<raw.count {
            let follow = raw.count - (i + 1)
            let length = i - start + 1
            let kind = Self.boundaryKind(raw, at: i, korean: isKorean)
            var eligible = false
            switch kind {
            case .sentence:
                eligible = follow >= 1
            case .clause:
                eligible = follow >= 2 && length >= minClause && !guarded(at: i)
            case .connective:
                eligible = follow >= 2 && length >= minConnective && tail >= connectiveTail && !guarded(at: i)
            case nil:
                eligible = false
            }
            guard eligible else { continue }
            if confirmed(start...i, previous: previous, older: older) { return i }
            // 앞 경계가 아직 확정되지 않았으면 뒤 경계도 기다립니다 (순서 보존).
            candidate = i
            break
        }
        if candidate != nil { return nil }
        return forcedBoundary(from: start, previous: previous, older: older)
    }

    /// 문장부호도 절 연결도 없는 아주 긴 꼬리: 미리보기 전용 임시 경계.
    private func forcedBoundary(from start: Int, previous: [String], older: [String]?) -> Int? {
        let tail = raw.count - start
        let limit = isKorean ? configuration.forcedTailTokensKO : configuration.forcedTailTokensEN
        let size = isKorean ? configuration.forcedUnitTokensKO : configuration.forcedUnitTokensEN
        guard tail >= limit else { return nil }
        // 꼬리에 낱말을 넉넉히 남기고, 가장 늦은 안전한 자리부터 찾습니다.
        let latest = raw.count - 1 - max(4, tail / 3)
        guard latest >= start + size - 1 else { return nil }
        for i in stride(from: latest, through: start + size - 1, by: -1) {
            if guarded(at: i) || Self.isGlue(norm[i], korean: isKorean) { continue }
            if confirmed(start...i, previous: previous, older: older) { return i }
        }
        return nil
    }

    /// 두 가설(위험 낱말이 들었으면 세 가설)에서 경계까지가 같은지.
    private func confirmed(_ range: ClosedRange<Int>, previous: [String], older: [String]?) -> Bool {
        guard stable(range, in: previous) else { return false }
        let risky = norm[range].contains { Self.isRisky($0, korean: isKorean) }
        return !risky || stable(range, in: older)
    }

    /// 숫자·날짜·부정·조동사를 가르는 자리인지.
    private func guarded(at i: Int) -> Bool {
        let last = norm[i]
        let next = i + 1 < norm.count ? norm[i + 1] : ""
        if Self.isNumberish(last, korean: isKorean) || Self.isNumberish(next, korean: isKorean) { return true }
        if Self.isDateWord(last, korean: isKorean) || Self.isDateWord(next, korean: isKorean) { return true }
        if Self.isNegation(next, korean: isKorean) { return true }
        if !isKorean, Self.auxiliaries.contains(last) { return true }
        return false
    }

    // MARK: - 작업과 결과

    /// 기억해 둔 같은 원문 번역으로 채울 수 있는 것은 채웁니다.
    /// 꼬리 번역의 기준: 바로 앞 확정 단위가 짧으면 그 단위부터(문맥으로 함께 번역), 아니면 확정 단위 뒤부터.
    /// 조합은 단위 0..<기준 의 번역 + 기준부터의 번역이므로 문맥 단위가 두 번 보이지 않습니다.
    var tailAnchor: Int {
        guard let last = units.last else { return 0 }
        let limit = isKorean ? configuration.contextUnitTokensKO : configuration.contextUnitTokensEN
        return last.raw.count <= limit ? units.count - 1 : units.count
    }

    private func tokenStart(of k: Int) -> Int { units[..<k].reduce(0) { $0 + $1.raw.count } }

    mutating func resolveFromCache(seq: () -> Int) {
        let anchor = tailAnchor
        for i in units.indices.prefix(anchor) where units[i].translation == nil {
            if let hit = cached(units[i].text) {
                units[i].translation = hit
                units[i].seq = seq()
            }
        }
        let text = previewText(from: tokenStart(of: anchor))
        if !text.isEmpty, tails[anchor]?.source != text, let hit = cached(text) {
            tails[anchor] = Tail(anchor: anchor == 0 ? 0 : units[anchor - 1].id, source: text, translation: hit, seq: seq())
        }
    }

    /// 다음에 번역할 것: 꼬리 기준 앞의 번역 없는 확정 단위, 그다음 (문맥 단위와 함께) 지금 꼬리.
    func nextJob() -> Job? {
        let anchor = tailAnchor
        if let k = units.indices.prefix(anchor).first(where: { units[$0].translation == nil }) {
            // 아직 보일 수 있는 조합이 하나도 없으면 (첫 미리보기, Live 미리보기 시작) 번역 없는 단위부터 끝까지를
            // 한 번에 번역해 먼저 보입니다. 단위 번역은 그다음.
            if composition() == nil {
                let text = previewText(from: tokenStart(of: k))
                if !text.isEmpty, tails[k]?.source != text {
                    return .tail(epoch: epoch, count: k, anchor: k == 0 ? 0 : units[k - 1].id, text: text)
                }
            }
            return .unit(id: units[k].id, text: units[k].text)
        }
        let text = previewText(from: tokenStart(of: anchor))
        guard !text.isEmpty, tails[anchor]?.source != text else { return nil }
        return .tail(epoch: epoch, count: anchor, anchor: anchor == 0 ? 0 : units[anchor - 1].id, text: text)
    }

    /// 번역 결과를 받습니다. 그 사이 단위가 버려졌거나 언어가 바뀌었으면 false.
    @discardableResult
    mutating func complete(_ job: Job, translation: String, seq: Int) -> Bool {
        remember(job.text, translation)
        switch job {
        case .unit(let id, _):
            guard let i = units.firstIndex(where: { $0.id == id }) else { return false }
            units[i].translation = translation
            units[i].seq = seq
            return true
        case .tail(let jobEpoch, let count, let anchor, let text):
            guard jobEpoch == epoch, count <= units.count, (count == 0 ? 0 : units[count - 1].id) == anchor else { return false }
            tails[count] = Tail(anchor: anchor, source: text, translation: translation, seq: seq)
            return true
        }
    }

    /// 겹치지 않는 조합 중 가장 새 것.
    func composition() -> Composition? {
        var best: Composition?
        var prefix: [String] = []
        var prefixSeq = 0
        for k in 0...units.count {
            if k > 0 {
                guard let t = units[k - 1].translation else { break }
                prefix.append(t)
                prefixSeq = max(prefixSeq, units[k - 1].seq)
            }
            var parts = prefix
            var seq = prefixSeq
            if let tail = tails[k] {
                parts.append(tail.translation)
                seq = max(seq, tail.seq)
            } else if !(k == units.count && previewTailText.isEmpty && k > 0) {
                continue
            }
            let text = Self.join(parts)
            guard !text.isEmpty else { continue }
            if best == nil || seq > best!.seq || (seq == best!.seq && k > best!.units) {
                best = Composition(text: text, seq: seq, units: k)
            }
        }
        return best
    }

    private func cached(_ text: String) -> String? { cache[text] }

    private mutating func remember(_ text: String, _ translation: String) {
        guard !text.isEmpty else { return }
        if cache[text] == nil { cacheOrder.append(text) }
        cache[text] = translation
        while cacheOrder.count > configuration.cacheLimit {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    // MARK: - 낱말 규칙

    enum BoundaryKind { case sentence, clause, connective }

    static func tokenize(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// 비교용 정규화 (`MeaningText`): 소문자, 글자·숫자·물음표, 뜻을 바꾸는 숫자 문장부호(1.5, −15, 10:30)만.
    /// 그래서 확정된 절의 "1.5" 가 "15" 로 고쳐지면 그 절을 무효화합니다.
    static func normalize(_ token: String) -> String { MeaningText.core(token) }

    static func join(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let closers = CharacterSet(charactersIn: ")]}\"'”’」』")
    private static let abbreviations: Set<String> = [
        "a.m.", "p.m.", "mr.", "mrs.", "ms.", "dr.", "st.", "vs.", "etc.", "e.g.", "i.e.", "no.", "u.s.", "jr.", "sr.",
        "approx.", "dept.", "inc.", "ltd.", "co.", "jan.", "feb.", "mar.", "apr.", "jun.", "jul.", "aug.", "sep.",
        "sept.", "oct.", "nov.", "dec.", "mon.", "tue.", "wed.", "thu.", "fri.", "sat.", "sun.",
    ]
    private static let clauseStartersEN: Set<String> = [
        "but", "so", "because", "although", "though", "however", "whereas", "while", "unless", "since", "then", "otherwise",
    ]
    private static let subjectsEN: Set<String> = ["i", "we", "you", "he", "she", "they", "it", "there", "this", "that"]
    private static let connectiveEndingsKO = [
        "는데", "은데", "인데", "지만", "니까", "면서", "어서", "아서", "해서", "었고", "았고", "였고", "했고", "겠고",
        "으며", "하며", "니다", "어요", "아요", "해요", "에요", "예요", "세요", "까요", "네요", "군요", "래요", "대요",
    ]

    static func boundaryKind(_ raw: [String], at i: Int, korean: Bool) -> BoundaryKind? {
        let token = raw[i]
        var core = token.lowercased()
        while let last = core.unicodeScalars.last, closers.contains(last) { core.unicodeScalars.removeLast() }
        guard let mark = core.last else { return nil }
        if ".!?。！？".contains(mark) {
            if core.hasSuffix("..") || abbreviations.contains(core) { return nil }
            // 머리글자 ("J.") 와 낱자 약어 ("U.S.")
            let letters = core.filter { $0.isLetter }
            if mark == ".", letters.count <= 1, !korean { return nil }
            if mark == ".", core.dropLast().contains(".") { return nil }
            return .sentence
        }
        if ",;:，、；".contains(mark) { return .clause }
        if korean {
            let n = normalize(token)
            if n.count >= 3, connectiveEndingsKO.contains(where: { n.hasSuffix($0) }) { return .connective }
            return nil
        }
        guard i + 1 < raw.count else { return nil }
        let next = normalize(raw[i + 1])
        if clauseStartersEN.contains(next) { return .connective }
        if next == "and", i + 2 < raw.count, subjectsEN.contains(normalize(raw[i + 2])) { return .connective }
        return nil
    }

    private static let numberWordsEN: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty",
        "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "billion", "dozen", "half",
        "quarter", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
        "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth",
        "nineteenth", "twentieth", "thirtieth", "percent", "dollars", "won", "am", "pm", "oclock",
    ]
    private static let dateWordsEN: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march",
        "april", "may", "june", "july", "august", "september", "october", "november", "december", "today", "tomorrow",
        "yesterday", "tonight", "noon", "midnight",
    ]
    /// 고유어·한자어 수사 (긴 것부터). 한 낱말이 수사들 + 단위·조사만으로 이루어질 때만 숫자로 봅니다
    /// ("열다섯", "열다섯 개는", "쉰", "이천", "삼월" 은 숫자, "만나서", "열심히", "천천히" 는 아님).
    private static let numeralStemsKO = [
        "하나", "다섯", "여섯", "일곱", "여덟", "아홉", "스물", "서른", "마흔", "예순", "일흔", "여든", "아흔",
        "둘", "셋", "넷", "열", "쉰", "한", "두", "세", "네", "스무",
        "일", "이", "삼", "사", "오", "육", "칠", "팔", "구", "십", "백", "천", "만", "억",
    ]
    private static let ambiguousStemsKO: Set<String> = [
        "한", "두", "세", "네", "열", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구", "십", "백", "천", "만", "억",
    ]
    private static let numeralSuffixKO = Set("개명시분초살번원일월주년은는이가을를도만에의째까지부터달러쯤씩반")

    static func isKoreanNumeral(_ n: String) -> Bool {
        var rest = Substring(n)
        var stems = 0
        while let stem = numeralStemsKO.first(where: { rest.hasPrefix($0) }) {
            rest = rest.dropFirst(stem.count)
            stems += 1
        }
        guard stems > 0, rest.count <= 4 else { return false }
        // 다른 뜻이 흔한 한 글자 수사 하나뿐이면 (예: "이", "사", "네", "만") 단위가 붙어야 숫자로 봅니다.
        if stems == 1, rest.isEmpty, ambiguousStemsKO.contains(n) { return false }
        return rest.allSatisfy { numeralSuffixKO.contains($0) }
    }
    private static let negationsEN: Set<String> = [
        "not", "no", "never", "none", "nothing", "neither", "nor", "without", "cannot", "dont", "doesnt", "didnt",
        "wont", "wouldnt", "cant", "couldnt", "shouldnt", "isnt", "arent", "wasnt", "werent", "havent", "hasnt", "hadnt",
    ]
    static let auxiliaries: Set<String> = [
        "do", "does", "did", "will", "would", "can", "could", "should", "must", "might", "may", "shall", "is", "are",
        "was", "were", "am", "have", "has", "had",
    ]

    static func isNumberish(_ n: String, korean: Bool) -> Bool {
        guard !n.isEmpty else { return false }
        if n.contains(where: \.isNumber) { return true }
        if korean { return isKoreanNumeral(n) }
        return numberWordsEN.contains(n)
    }

    static func isDateWord(_ n: String, korean: Bool) -> Bool {
        guard !n.isEmpty else { return false }
        if korean {
            return n.contains("요일") || n.hasPrefix("오전") || n.hasPrefix("오후") || n.hasPrefix("내일") || n.hasPrefix("오늘")
                || n.hasPrefix("어제") || n.hasPrefix("다음") || n.hasPrefix("이번") || n.hasPrefix("지난")
        }
        return dateWordsEN.contains(n)
    }

    static func isNegation(_ n: String, korean: Bool) -> Bool {
        guard !n.isEmpty else { return false }
        if korean {
            if n == "안" || n == "못" { return true }
            return ["않", "없", "아니", "아닙", "못하", "못해", "못했", "안돼", "안되", "안됩", "안해", "안하", "안했",
                    "마세", "마십", "마요", "말고", "말아", "말라", "말자", "말기"].contains { n.hasPrefix($0) }
        }
        return negationsEN.contains(n) || n.hasSuffix("nt") && n.count > 3 && auxiliaries.contains(String(n.dropLast(2)))
    }

    /// 숫자·부정·날짜처럼 바뀌면 뜻이 뒤집히는 낱말 (이런 낱말이 든 단위는 세 가설 동안 같아야 확정).
    static func isRisky(_ n: String, korean: Bool) -> Bool {
        isNumberish(n, korean: korean) || isDateWord(n, korean: korean) || isNegation(n, korean: korean)
            || (korean && (n.contains("않") || n.contains("없") || n.hasSuffix("지마") || n.hasSuffix("지말")))
    }

    /// 꼬리 끝에서 아직 보이지 않을 낱말: 문장부호 없이 끝났고, 바로 뒤에 부정·숫자가 와서 뜻이 바뀔 수 있음.
    static func isPending(_ rawToken: String, korean: Bool) -> Bool {
        guard let mark = rawToken.last, !".!?。！？,;:，、；…".contains(mark) else { return false }
        let n = normalize(rawToken)
        guard !n.isEmpty else { return false }
        if korean {
            return (n.count >= 2 && (n.hasSuffix("지") || n.hasSuffix("지는") || n.hasSuffix("지도"))) || isNumberish(n, korean: true)
        }
        return auxiliaries.contains(n) || isNumberish(n, korean: false) || isDateWord(n, korean: false)
    }

    /// 강제 경계로 쓰기 나쁜 이음 낱말 (관사·전치사·조사 하나뿐인 낱말 등).
    static func isGlue(_ n: String, korean: Bool) -> Bool {
        if korean { return n.count <= 1 }
        return ["the", "a", "an", "of", "to", "in", "on", "at", "for", "with", "and", "or", "by", "from", "as", "that",
                "this", "my", "our", "your", "their", "his", "her", "its", "very", "more", "most"].contains(n)
    }
}
