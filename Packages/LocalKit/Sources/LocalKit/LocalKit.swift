import Foundation

/// The two locally supported whisper.cpp GGML models.
///
/// `turbo` (whisper large-v3-turbo, F16) is the default. `q5` is the 5-bit quantized
/// variant of the same model. LocalKit never substitutes one for the other: if the
/// requested model is missing or fails to load, `LocalRecognizer.start` throws.
public enum LocalModel: String, CaseIterable, Sendable {
    case turbo
    case q5

    /// The default model for live captions.
    public static let `default`: LocalModel = .turbo
}

/// One caption update from `LocalRecognizer`.
///
/// Every utterance gets a stable `id`. Zero or more partial updates (`isFinal == false`)
/// are followed by exactly one final update with the same `id`. A final with an empty
/// `source` means "the partials for this id were not speech; remove the caption".
/// `language` is `"en"` or `"ko"` — the transcription language (never a translation).
public struct LocalUpdate: Sendable, Equatable {
    public let id: UUID
    public let source: String
    public let language: String
    public let isFinal: Bool

    public init(id: UUID, source: String, language: String, isFinal: Bool) {
        self.id = id
        self.source = source
        self.language = language
        self.isFinal = isFinal
    }
}

/// Errors thrown by LocalKit.
public enum LocalKitError: Error, LocalizedError, Sendable, Equatable {
    case modelNotInstalled(LocalModel)
    case modelLoadFailed(LocalModel, String)
    case metalUnavailable(String)
    case downloadFailed(LocalModel, String)
    case digestMismatch(LocalModel, expected: String, actual: String)
    case sizeMismatch(LocalModel, expected: Int64, actual: Int64)
    case translationNotInstalled(from: String, to: String)
    case unsupportedLanguage(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotInstalled(let m):
            return "로컬 모델(\(m.rawValue))이 설치되어 있지 않습니다. 먼저 설치하세요."
        case .modelLoadFailed(let m, let why):
            return "로컬 모델(\(m.rawValue))을 불러오지 못했습니다: \(why)"
        case .metalUnavailable(let why):
            return "Metal GPU를 사용할 수 없습니다: \(why)"
        case .downloadFailed(let m, let why):
            return "모델(\(m.rawValue)) 다운로드 실패: \(why)"
        case .digestMismatch(let m, let e, let a):
            return "모델(\(m.rawValue)) SHA-256 불일치 (기대 \(e), 실제 \(a))"
        case .sizeMismatch(let m, let e, let a):
            return "모델(\(m.rawValue)) 크기 불일치 (기대 \(e), 실제 \(a))"
        case .translationNotInstalled(let f, let t):
            return "Apple 번역 언어팩(\(f)→\(t))이 설치되어 있지 않습니다."
        case .unsupportedLanguage(let l):
            return "지원하지 않는 언어: \(l) (en/ko만 지원)"
        }
    }
}

/// Language identifiers used across Maru: "en", "ko", or nil for automatic EN/KO detection.
enum LanguageCode {
    static let supported: Set<String> = ["en", "ko"]

    /// Normalizes "en-US", "ko_KR", "KO" etc. to "en"/"ko"; anything else -> nil.
    static func normalize(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        let base = String(raw.prefix { $0 != "-" && $0 != "_" })
        return supported.contains(base) ? base : nil
    }

    static func other(_ code: String) -> String { code == "ko" ? "en" : "ko" }
}
