import Foundation

/// 언어 식별자는 계약에 따라 "en" / "ko" / nil(자동) 만 사용합니다.
public enum Lang {
    public static let english = "en"
    public static let korean = "ko"

    /// 상대 언어(번역 대상).
    public static func target(for source: String) -> String {
        source == korean ? english : korean
    }

    /// 엔진이 보고한 언어를 "en"/"ko" 로 정규화합니다.
    /// 그 발화에 대해 엔진이 보고한 en/ko 를 우선하고(방향을 바꾼 뒤 늦게 도착한 이전 발화도 원래 언어 유지),
    /// 엔진 값이 없거나 en/ko 가 아닐 때만 현재 고정 방향, 그다음 한글 포함 여부로 판단합니다.
    public static func normalize(reported: String?, text: String, fixed: String?) -> String {
        if let reported {
            let lower = reported.lowercased()
            if lower.hasPrefix("ko") { return korean }
            if lower.hasPrefix("en") { return english }
        }
        if let fixed { return fixed }
        return containsHangul(text) ? korean : english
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

    public static func displayName(_ code: String) -> String {
        code == korean ? "한국어" : "영어"
    }

    public static func shortName(_ code: String) -> String {
        code == korean ? "KO" : "EN"
    }
}

/// 통역 방향. 자동이면 엔진에 nil 을 전달합니다.
public enum Direction: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case enToKo
    case koToEn

    public var id: String { rawValue }

    /// 엔진에 넘길 원문 언어 (nil = 자동 감지).
    public var sourceLanguage: String? {
        switch self {
        case .auto: nil
        case .enToKo: Lang.english
        case .koToEn: Lang.korean
        }
    }

    public var label: String {
        switch self {
        case .auto: "자동 감지"
        case .enToKo: "영어 → 한국어"
        case .koToEn: "한국어 → 영어"
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: "자동"
        case .enToKo: "EN → KO"
        case .koToEn: "KO → EN"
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

    public var label: String {
        switch self {
        case .local: "로컬 (이 Mac)"
        case .live: "Gemini Live"
        }
    }

    public var shortLabel: String {
        switch self {
        case .local: "로컬"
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

    public var title: String {
        switch self {
        case .localOnly: "완전 로컬"
        case .localWithDecision: "로컬 + Gemini 교정"
        case .live: "Gemini Live"
        case .liveWithDecision: "Gemini Live + 교정"
        }
    }

    /// 사용자에게 보여 주는 정확한 범위 설명. ② 문구는 요구 사항에 따라 그대로 유지해야 합니다.
    public var detail: String {
        switch self {
        case .localOnly: "음성과 텍스트 모두 이 Mac에서 처리 · 아무것도 전송하지 않음"
        case .localWithDecision: "음성은 이 Mac에서 처리 · 교정용 텍스트만 Google에 전송"
        case .live: "음성을 Google Gemini Live로 전송 · 인식과 번역을 Google에서 처리"
        case .liveWithDecision: "음성을 Google Gemini Live로 전송 · 교정용 텍스트도 Google에 전송"
        }
    }

    public var sendsAudio: Bool { mode == .live }
    public var sendsText: Bool { decision }
    public var sendsAnything: Bool { sendsAudio || sendsText }
    public var needsKey: Bool { sendsAnything }
}
