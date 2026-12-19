import Foundation
import NaturalLanguage

/// 통역에 사용하는 두 언어 쌍 (항상 서로 다른 두 언어).
public struct LanguagePair: Hashable, Codable, Sendable {
    public var first: String
    public var second: String

    public static let defaultPair = LanguagePair(first: Lang.english, second: Lang.korean)

    public init(first: String, second: String) {
        let a = Lang.canonical(first) ?? Lang.english
        let bRaw = Lang.canonical(second) ?? Lang.korean
        let b = bRaw == a ? (a == Lang.korean ? Lang.english : Lang.korean) : bRaw
        self.first = a
        self.second = b
    }

    public func other(than code: String) -> String {
        code == second ? first : second
    }

    public var swapped: LanguagePair { LanguagePair(first: second, second: first) }

    public func contains(_ code: String) -> Bool {
        first == code || second == code
    }

    /// 현재 모델이 지원하지 않는 언어가 들어 있으면 지원하는 언어로 안전하게 맞춥니다.
    public func clamped(to supported: [String]) -> LanguagePair {
        let set = Set(supported)
        guard supported.count >= 2 else { return .defaultPair }
        let aOK = set.contains(first)
        let bOK = set.contains(second)
        if aOK && bOK && first != second { return self }
        func fallback(excluding other: String) -> String {
            for preferred in [Lang.english, Lang.korean] where preferred != other && set.contains(preferred) {
                return preferred
            }
            return supported.first { $0 != other } ?? Lang.english
        }
        let newA = aOK ? first : fallback(excluding: bOK ? second : "")
        let newB = (bOK && second != newA) ? second : fallback(excluding: newA)
        return LanguagePair(first: newA, second: newB)
    }
}

/// 지원 언어 식별자(ISO 639-1 2글자 코드, Apple 번역과 Whisper/Gemini Live 공통 25개 언어).
public enum Lang {
    public static let english = "en"
    public static let korean = "ko"

    /// Apple 번역 + Whisper + Gemini Live가 공통으로 지원하는 25개 언어.
    public static let allSupported: [String] = [
        "en", "ko", "ja", "zh", "es", "fr", "de", "it", "pt", "nl", "pl", "ar", "vi",
        "ru", "hi", "id", "th", "tr", "uk", "da", "fi", "he", "ms", "no", "sv",
    ]

    /// 드롭다운 상단에 자주 쓰는 언어로 배치할 기본 순서.
    public static let quickPick: [String] = ["en", "ko", "ja", "zh"]

    private static let supportedSet = Set(allSupported)

    /// BCP-47 태그("en-US", "ko_KR", "zh-Hans", "nb-NO", "iw")를 표준 2글자 코드로 정규화합니다.
    public static func canonical(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        var base = String(raw.prefix { $0 != "-" && $0 != "_" })
        if base == "nb" || base == "nn" { base = "no" }
        if base == "iw" { base = "he" }
        return supportedSet.contains(base) ? base : nil
    }

    /// 상대 언어(번역 대상).
    public static func target(for source: String, in pair: LanguagePair = .defaultPair) -> String {
        pair.other(than: source)
    }

    /// 엔진이 보고한 언어를 현재 쌍 안의 표준 코드로 정규화합니다.
    /// 그 발화에 대해 엔진이 보고한 언어를 우선하고(방향을 바꾼 뒤 늦게 도착한 이전 발화도 원래 언어 유지),
    /// 엔진 값이 없거나 알 수 없을 때만 현재 고정 방향, 그다음 문자/언어 감지로 판단합니다.
    public static func normalize(reported: String?, text: String, fixed: String?,
                                 pair: LanguagePair = .defaultPair) -> String {
        if let code = canonical(reported), pair.contains(code) {
            return code
        }
        if let fixed = canonical(fixed), pair.contains(fixed) { return fixed }
        if pair == .defaultPair || pair == .defaultPair.swapped {
            return containsHangul(text) ? korean : english
        }
        if containsHangul(text), pair.contains(korean) { return korean }
        if text.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) {
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = [NLLanguage(rawValue: pair.first), NLLanguage(rawValue: pair.second)]
            recognizer.processString(text)
            if let dominant = recognizer.dominantLanguage, let code = canonical(dominant.rawValue), pair.contains(code) {
                return code
            }
        }
        return pair.first
    }

    public static func containsHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { isHangul($0) }
    }

    static func isHangul(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF:
            return true
        default:
            return false
        }
    }

    public static func displayName(_ code: String, lang: AppLanguage = AppLanguage.active) -> String {
        switch canonical(code) ?? code.lowercased() {
        case "en": lang.t("영어", "English")
        case "ko": lang.t("한국어", "Korean")
        case "ja": lang.t("일본어", "Japanese")
        case "zh": lang.t("중국어", "Chinese")
        case "es": lang.t("스페인어", "Spanish")
        case "fr": lang.t("프랑스어", "French")
        case "de": lang.t("독일어", "German")
        case "it": lang.t("이탈리아어", "Italian")
        case "pt": lang.t("포르투갈어", "Portuguese")
        case "nl": lang.t("네덜란드어", "Dutch")
        case "pl": lang.t("폴란드어", "Polish")
        case "ar": lang.t("아랍어", "Arabic")
        case "vi": lang.t("베트남어", "Vietnamese")
        case "ru": lang.t("러시아어", "Russian")
        case "hi": lang.t("힌디어", "Hindi")
        case "id": lang.t("인도네시아어", "Indonesian")
        case "th": lang.t("태국어", "Thai")
        case "tr": lang.t("튀르키예어", "Turkish")
        case "uk": lang.t("우크라이나어", "Ukrainian")
        case "da": lang.t("덴마크어", "Danish")
        case "fi": lang.t("핀란드어", "Finnish")
        case "he": lang.t("히브리어", "Hebrew")
        case "ms": lang.t("말레이어", "Malay")
        case "no": lang.t("노르웨이어", "Norwegian")
        case "sv": lang.t("스웨덴어", "Swedish")
        default: code.uppercased()
        }
    }

    public static func nativeName(_ code: String) -> String {
        switch canonical(code) ?? code.lowercased() {
        case "en": "English"
        case "ko": "한국어"
        case "ja": "日本語"
        case "zh": "中文"
        case "es": "Español"
        case "fr": "Français"
        case "de": "Deutsch"
        case "it": "Italiano"
        case "pt": "Português"
        case "nl": "Nederlands"
        case "pl": "Polski"
        case "ar": "العربية"
        case "vi": "Tiếng Việt"
        case "ru": "Русский"
        case "hi": "हिन्दी"
        case "id": "Bahasa Indonesia"
        case "th": "ไทย"
        case "tr": "Türkçe"
        case "uk": "Українська"
        case "da": "Dansk"
        case "fi": "Suomi"
        case "he": "עברית"
        case "ms": "Bahasa Melayu"
        case "no": "Norsk"
        case "sv": "Svenska"
        default: code.uppercased()
        }
    }

    public static func shortName(_ code: String) -> String {
        (canonical(code) ?? code).uppercased()
    }
}

/// 통역 방향 (현재 `LanguagePair` 기준).
/// - `.auto`: 양방향 자동 감지 (`first ↔ second`)
/// - `.enToKo` (`.firstToSecond`): `first → second`
/// - `.koToEn` (`.secondToFirst`): `second → first`
public enum Direction: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case enToKo
    case koToEn

    public static let firstToSecond = Direction.enToKo
    public static let secondToFirst = Direction.koToEn

    public var id: String { rawValue }

    /// 기본 쌍(`en ↔ ko`) 기준 엔진에 넘길 원문 언어 (nil = 자동 감지).
    public var sourceLanguage: String? { sourceLanguage(in: .defaultPair) }

    /// 주어진 언어 쌍에서 엔진에 넘길 원문 언어 (nil = 양방향 자동 감지).
    public func sourceLanguage(in pair: LanguagePair) -> String? {
        switch self {
        case .auto: nil
        case .enToKo: pair.first
        case .koToEn: pair.second
        }
    }

    public var label: String { label(in: AppLanguage.active, pair: .defaultPair) }

    public func label(in lang: AppLanguage, pair: LanguagePair = .defaultPair) -> String {
        switch self {
        case .auto: lang.t("자동 감지", "Auto-detect")
        case .enToKo: "\(Lang.displayName(pair.first, lang: lang)) → \(Lang.displayName(pair.second, lang: lang))"
        case .koToEn: "\(Lang.displayName(pair.second, lang: lang)) → \(Lang.displayName(pair.first, lang: lang))"
        }
    }

    public var shortLabel: String { shortLabel(in: AppLanguage.active, pair: .defaultPair) }

    public func shortLabel(in lang: AppLanguage, pair: LanguagePair = .defaultPair) -> String {
        switch self {
        case .auto: lang.t("자동", "Auto")
        case .enToKo: "\(Lang.shortName(pair.first)) → \(Lang.shortName(pair.second))"
        case .koToEn: "\(Lang.shortName(pair.second)) → \(Lang.shortName(pair.first))"
        }
    }
}

/// 음성 처리 엔진. 교정(Decision) 토글과는 독립적으로 선택합니다.
public enum ProcessingMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// 이 Mac 에서 로컬 음성 인식 모델(Whisper 또는 Cohere Transcribe)로 인식하고 Apple 번역으로 번역 (키 불필요).
    case local
    /// 음성을 Gemini Live 로 보내 인식과 번역을 함께 받음 (키 필요).
    case live

    public var id: String { rawValue }

    public var label: String { label(in: AppLanguage.active) }

    public func label(in lang: AppLanguage) -> String {
        switch self {
        case .local: lang.t("로컬 (이 Mac)", "Local (This Mac)")
        case .live: "Gemini Live"
        }
    }

    public var shortLabel: String { shortLabel(in: AppLanguage.active) }

    public func shortLabel(in lang: AppLanguage) -> String {
        switch self {
        case .local: lang.t("로컬", "Local")
        case .live: "Gemini Live"
        }
    }
}

/// 네 가지 네트워크 범위. 처리 엔진 × 교정 토글로 결정됩니다.
public enum NetworkScope: Int, CaseIterable, Sendable, Identifiable {
    case localOnly = 1
    case localWithDecision = 2
    case live = 3
    case liveWithDecision = 4

    public init(mode: ProcessingMode, decision: Bool) {
        switch (mode, decision) {
        case (.local, false): self = .localOnly
        case (.local, true): self = .localWithDecision
        case (.live, false): self = .live
        case (.live, true): self = .liveWithDecision
        }
    }

    public var id: Int { rawValue }

    public var mode: ProcessingMode { self == .localOnly || self == .localWithDecision ? .local : .live }
    public var decision: Bool { self == .localWithDecision || self == .liveWithDecision }

    /// ① ② ③ ④
    public var badge: String {
        switch self {
        case .localOnly: "①"
        case .localWithDecision: "②"
        case .live: "③"
        case .liveWithDecision: "④"
        }
    }

    public var title: String { title(in: AppLanguage.active) }

    public func title(in lang: AppLanguage) -> String {
        switch self {
        case .localOnly: lang.t("완전 로컬", "Fully Local")
        case .localWithDecision: lang.t("로컬 + Gemini 교정", "Local + Gemini Correction")
        case .live: "Gemini Live"
        case .liveWithDecision: lang.t("Gemini Live + 교정", "Gemini Live + Correction")
        }
    }

    /// 사용자에게 보여 주는 정확한 범위 설명. ② 문구는 요구 사항에 따라 그대로 유지해야 합니다.
    public var detail: String { detail(in: AppLanguage.active) }

    public func detail(in lang: AppLanguage) -> String {
        switch self {
        case .localOnly:
            lang.t("음성과 텍스트 모두 이 Mac에서 처리 · 아무것도 전송하지 않음",
                   "Audio and text stay on this Mac · Nothing sent")
        case .localWithDecision:
            lang.t("음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송",
                   "Audio stays on this Mac · Only correction text sent to Google")
        case .live:
            lang.t("음성을 Google Gemini Live로 전송 · 인식과 번역을 Google에서 처리",
                   "Audio sent to Google Gemini Live · Recognition & translation on Google")
        case .liveWithDecision:
            lang.t("음성을 Google Gemini Live로 전송 · 교정용 텍스트도 Google에 전송",
                   "Audio sent to Google Gemini Live · Correction text also sent to Google")
        }
    }

    public var sendsAudio: Bool { mode == .live }
    public var sendsText: Bool { decision }
    public var sendsAnything: Bool { sendsAudio || sendsText }
    public var needsKey: Bool { sendsAnything }
}
