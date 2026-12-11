import Foundation

/// 짧은 이름 사전 항목: 표준형(canonical) + 인식 오류 변형(variants).
/// 예) canonical "Kubernetes", variants ["쿠버네티스", "cube netties"]
public struct DictionaryEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var canonical: String
    public var variants: [String]

    public init(id: UUID = UUID(), canonical: String, variants: [String]) {
        self.id = id
        self.canonical = canonical
        self.variants = variants
    }

    /// 공백 정리, 빈 값·중복·표준형과 완전히 같은 값을 제외한 변형 목록.
    public var cleanedVariants: [String] {
        let canon = canonical.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var out: [String] = []
        for v in variants {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t != canon else { continue }
            let key = DictionaryMatcher.fold(t)
            if seen.insert(key).inserted { out.append(t) }
        }
        return out
    }

    public var isUsable: Bool {
        !canonical.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !cleanedVariants.isEmpty
    }
}

public struct DictionaryMatch: Sendable, Equatable {
    public let range: Range<String.Index>
    public let matched: String
    public let candidates: [String]
}

/// 같은 원문 표현 + 같은 후보 집합으로 묶인 일치 항목. Decision 은 그룹당 1회 호출됩니다.
public struct CorrectionGroup: Sendable, Equatable {
    public let original: String
    public let ranges: [Range<String.Index>]
    public let candidates: [String]
}

/// 교정 적용 전(번역 전) 중간 기록.
public struct PendingCorrection: Sendable, Equatable {
    public let id: UUID
    public let original: String
    public let replacement: String
    public let occurrences: Int
}

public enum DecisionLimits {
    /// Decision 으로 보내는 문맥의 최대 글자 수 (후보가 든 현재 문장만, 생략 기호 포함).
    public static let maxContextCharacters = 160
    /// 한 자막에서 Decision 을 호출할 최대 그룹 수.
    public static let maxGroupsPerCaption = 4
}

public enum DictionaryMatcher {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    /// 이름 뒤에 붙는 한국어 조사 (긴 것부터).
    static let particles: [String] = [
        "으로부터", "에게서", "한테서", "으로서", "으로써", "이라고", "이라는", "이에요", "입니다", "에서는",
        "에게는", "께서는", "이랑은", "까지", "부터", "에서", "에게", "한테", "께서", "으로", "처럼", "보다",
        "하고", "이랑", "이나", "이야", "이고", "이며", "라고", "라는", "예요", "이다", "님이", "님은", "님을",
        "님의", "님께", "님", "씨", "은", "는", "이", "가", "을", "를", "의", "에", "와", "과", "도", "로",
        "만", "께", "랑", "나", "야", "아", "요",
    ]

    public static func fold(_ s: String) -> String {
        s.folding(options: options, locale: nil)
    }

    static func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    static func isHangul(_ c: Character) -> Bool {
        c.unicodeScalars.contains { Lang.isHangul($0) }
    }

    static func sameScript(_ a: Character, _ b: Character) -> Bool {
        guard isWordChar(a), isWordChar(b) else { return false }
        return isHangul(a) == isHangul(b)
    }

    static func leftBoundaryOK(_ text: String, _ r: Range<String.Index>) -> Bool {
        guard r.lowerBound > text.startIndex else { return true }
        let prev = text[text.index(before: r.lowerBound)]
        return !sameScript(prev, text[r.lowerBound])
    }

    static func rightBoundaryOK(_ text: String, _ r: Range<String.Index>) -> Bool {
        guard r.upperBound < text.endIndex else { return true }
        let next = text[r.upperBound]
        let last = text[text.index(before: r.upperBound)]
        guard isWordChar(next) else { return true }
        if isHangul(next) {
            if !isHangul(last) { return true } // 라틴 이름 + 한글 (조사 등)
            let rest = text[r.upperBound...]
            for p in particles where rest.hasPrefix(p) {
                let after = text.index(r.upperBound, offsetBy: p.count)
                if after == text.endIndex || !isWordChar(text[after]) { return true }
            }
            return false
        }
        return !sameScript(last, next)
    }

    /// 사전 변형이 원문에 나타난 위치. 겹치면 더 이른/더 긴 일치를 택하고,
    /// 같은 범위가 여러 표준형에 해당하면 후보를 합칩니다. 이미 표준형인 경우는 제외합니다.
    public static func matches(in text: String, entries: [DictionaryEntry]) -> [DictionaryMatch] {
        guard !text.isEmpty else { return [] }
        var found: [(range: Range<String.Index>, canonical: String)] = []
        for entry in entries where entry.isUsable {
            let canonical = entry.canonical.trimmingCharacters(in: .whitespacesAndNewlines)
            for variant in entry.cleanedVariants {
                var start = text.startIndex
                while start < text.endIndex,
                      let r = text.range(of: variant, options: options, range: start..<text.endIndex) {
                    if leftBoundaryOK(text, r), rightBoundaryOK(text, r) {
                        found.append((r, canonical))
                    }
                    start = text.index(after: r.lowerBound)
                }
            }
        }
        guard !found.isEmpty else { return [] }

        found.sort {
            if $0.range.lowerBound != $1.range.lowerBound { return $0.range.lowerBound < $1.range.lowerBound }
            return text.distance(from: $0.range.lowerBound, to: $0.range.upperBound)
                > text.distance(from: $1.range.lowerBound, to: $1.range.upperBound)
        }

        var result: [DictionaryMatch] = []
        var current: (range: Range<String.Index>, candidates: [String])?
        func flush() {
            guard let cur = current else { return }
            let matched = String(text[cur.range])
            let candidates = Array(Set(cur.candidates)).sorted()
            if !candidates.contains(matched) {
                result.append(DictionaryMatch(range: cur.range, matched: matched, candidates: candidates))
            }
            current = nil
        }
        var lastUpper = text.startIndex
        for f in found {
            if let cur = current, cur.range == f.range {
                current?.candidates.append(f.canonical)
                continue
            }
            guard f.range.lowerBound >= lastUpper else { continue }
            flush()
            current = (f.range, [f.canonical])
            lastUpper = f.range.upperBound
        }
        flush()
        return result
    }

    public static func groups(in text: String, entries: [DictionaryEntry]) -> [CorrectionGroup] {
        var order: [String] = []
        var map: [String: (original: String, ranges: [Range<String.Index>], candidates: [String])] = [:]
        for m in matches(in: text, entries: entries) {
            let key = fold(m.matched) + "\u{1F}" + m.candidates.joined(separator: "\u{1E}")
            if map[key] == nil {
                order.append(key)
                map[key] = (m.matched, [m.range], m.candidates)
            } else {
                map[key]?.ranges.append(m.range)
            }
        }
        return order.compactMap { key in
            map[key].map { CorrectionGroup(original: $0.original, ranges: $0.ranges, candidates: $0.candidates) }
        }
    }

    /// Decision 에 보낼 제한 문맥.
    /// 후보가 들어 있는 현재 발화의 그 문장 안에서만, 후보를 중심으로 자릅니다.
    /// 이전 발화(다른 자막)는 절대 포함하지 않습니다. 생략 표시("…")까지 포함해 `limit` 글자를 넘지 않습니다.
    public static func boundedContext(source: String, focus: Range<String.Index>?,
                                      limit: Int = DecisionLimits.maxContextCharacters) -> String {
        let limit = max(8, limit)
        // 1) 후보가 포함된 문장으로 좁힘.
        var scope = source.startIndex..<source.endIndex
        if let focus {
            source.enumerateSubstrings(in: source.startIndex..<source.endIndex, options: .bySentences) { _, r, _, stop in
                if r.lowerBound <= focus.lowerBound && focus.upperBound <= r.upperBound {
                    scope = r
                    stop = true
                }
            }
        }
        let sentence = source[scope].trimmingCharacters(in: .whitespacesAndNewlines)
        guard sentence.count > limit else { return sentence }

        // 2) 문장 안에서 후보 중심 창. 생략 기호 길이도 한도에 포함.
        let chars = Array(sentence)
        var focusStart = 0, focusLen = 0
        if let focus {
            let text = String(source[focus])
            if let r = sentence.range(of: text) {
                focusStart = sentence.distance(from: sentence.startIndex, to: r.lowerBound)
                focusLen = text.count
            }
        }
        var window = limit - 2 // 양쪽 "…" 자리
        window = max(focusLen, window)
        var start = max(0, focusStart - (window - focusLen) / 2)
        start = min(start, max(0, chars.count - window))
        let end = min(chars.count, start + window)
        var out = String(chars[start..<end])
        if start > 0 { out = "…" + out }
        if end < chars.count { out += "…" }
        if out.count > limit { out = String(out.prefix(limit)) }
        return out
    }

    /// 채택된 그룹의 일치 범위만 교체합니다 (같은 단어가 다른 곳에 있어도 일치하지 않은 곳은 그대로).
    public static func applying(_ adoptions: [(group: CorrectionGroup, replacement: String)], to text: String)
        -> (source: String, segments: [SourceSegment], corrections: [PendingCorrection]) {
        var pending: [PendingCorrection] = []
        var edits: [(range: Range<String.Index>, replacement: String, id: UUID)] = []
        for adoption in adoptions {
            let id = UUID()
            pending.append(PendingCorrection(id: id, original: adoption.group.original,
                                             replacement: adoption.replacement,
                                             occurrences: adoption.group.ranges.count))
            for r in adoption.group.ranges { edits.append((r, adoption.replacement, id)) }
        }
        edits.sort { $0.range.lowerBound < $1.range.lowerBound }

        var segments: [SourceSegment] = []
        var cursor = text.startIndex
        for edit in edits where edit.range.lowerBound >= cursor {
            if cursor < edit.range.lowerBound {
                segments.append(.text(String(text[cursor..<edit.range.lowerBound])))
            }
            segments.append(.corrected(edit.replacement, recordID: edit.id))
            cursor = edit.range.upperBound
        }
        if cursor < text.endIndex { segments.append(.text(String(text[cursor...]))) }
        let source = segments.map(\.text).joined()
        return (source, segments, pending)
    }
}
