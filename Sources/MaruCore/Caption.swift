import Foundation

/// 엔진(로컬/Live)에서 들어오는 인식 업데이트. 같은 발화는 같은 UUID 로 중간 → 최종 순서로 옵니다.
public struct RecognitionUpdate: Sendable, Equatable {
    public var id: UUID
    public var source: String
    /// Live 는 번역을 함께 보냅니다. 로컬은 nil 이며 Apple 번역으로 비동기 번역합니다.
    public var translation: String?
    public var language: String?
    public var isFinal: Bool

    public init(id: UUID, source: String, translation: String? = nil, language: String?, isFinal: Bool) {
        self.id = id
        self.source = source
        self.translation = translation
        self.language = language
        self.isFinal = isFinal
    }
}

/// 교정 1건의 전/후 기록 (단어 클릭 시 표시).
public struct CorrectionRecord: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let original: String
    public let replacement: String
    public let occurrences: Int
    public let translationBefore: String
    public let translationAfter: String

    public init(id: UUID = UUID(), original: String, replacement: String, occurrences: Int,
                translationBefore: String, translationAfter: String) {
        self.id = id
        self.original = original
        self.replacement = replacement
        self.occurrences = occurrences
        self.translationBefore = translationBefore
        self.translationAfter = translationAfter
    }
}

/// 원문 표시 조각. 교정된 단어는 클릭할 수 있도록 기록 ID 를 가집니다.
public enum SourceSegment: Sendable, Equatable {
    case text(String)
    case corrected(String, recordID: UUID)

    public var text: String {
        switch self {
        case .text(let s): s
        case .corrected(let s, _): s
        }
    }
}

public enum CorrectionState: Sendable, Equatable {
    /// 사전 후보 없음 또는 교정 꺼짐.
    case none
    /// Gemini Decision 응답 또는 로컬 재번역 대기 중.
    case checking
    /// 교정이 원자적으로 적용됨.
    case applied
    /// 기권/오류/취소 → 원문 유지.
    case kept
}

public enum TranslationStatus: Sendable, Equatable {
    case pending
    case done
    case failed(String)
}

public struct Caption: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let engine: ProcessingMode
    public let createdAt: Date
    public internal(set) var source: String
    public internal(set) var sourceLanguage: String
    public internal(set) var translation: String
    public internal(set) var isFinal: Bool
    /// 원문이 바뀔 때마다 증가하는 버전.
    public internal(set) var revision: Int
    /// 현재 표시 중인 번역이 해당하는 원문 버전 (0 = 아직 없음).
    public internal(set) var translatedRevision: Int
    public internal(set) var translationStatus: TranslationStatus
    public internal(set) var segments: [SourceSegment]
    public internal(set) var corrections: [CorrectionRecord]
    public internal(set) var correctionState: CorrectionState

    public var targetLanguage: String { Lang.target(for: sourceLanguage) }
    public var isTranslationCurrent: Bool { translatedRevision == revision }

    public func correction(_ id: UUID) -> CorrectionRecord? {
        corrections.first { $0.id == id }
    }
}
