import Foundation

/// The locally supported speech-recognition models.
///
/// `turbo` (whisper large-v3-turbo, F16) is the default and `q5` its 5-bit quantization, both run by
/// whisper.cpp on the Metal GPU. `cohereNano` (Cohere Transcribe 2.0 Nano, 450M parameters, INT8
/// encoder + FP16 decoder) and `cohere2B` (Cohere Transcribe 2.0, 2B parameters, FP16) run on Core ML
/// through FluidAudio's `CoherePipeline`. LocalKit never substitutes one model for another: if the
/// requested model is missing or fails to load, `LocalRecognizer.start` throws.
///
/// The raw values are persisted by the app ("turbo"/"q5" are the values earlier builds saved).
public enum LocalModel: String, CaseIterable, Sendable {
    case turbo
    case q5
    case cohereNano = "cohere-2.0-nano"
    case cohere2B = "cohere-2.0"

    /// The default model for live captions.
    public static let `default`: LocalModel = .turbo

    public enum Family: String, Sendable { case whisper, cohere }

    public var family: Family {
        switch self {
        case .turbo, .q5: .whisper
        case .cohereNano, .cohere2B: .cohere
        }
    }

    /// Bytes downloaded by `LocalModels.install` (exact sum of the pinned files).
    public var downloadBytes: Int64 { ModelCatalog.spec(self).totalBytes }

    /// Languages supported for on-device interpretation (ASR ∩ Apple Translation) by this model.
    /// Whisper supports all 25 Apple Translation languages; Cohere Transcribe 2.0 supports 14 ASR
    /// languages of which 13 (all except Greek `el`) have on-device Apple Translation packs.
    public var supportedLanguages: [String] {
        switch family {
        case .whisper: Self.whisperTranslationLanguages
        case .cohere: Self.cohereTranslationLanguages
        }
    }

    public func supports(language: String) -> Bool {
        guard let code = LanguageCode.normalize(language) else { return false }
        return supportedLanguages.contains(code)
    }

    /// 25 languages supported by both whisper.cpp large-v3-turbo and Apple Translation.
    public static let whisperTranslationLanguages: [String] = [
        "en", "ko", "ja", "zh", "es", "fr", "de", "it", "pt", "nl", "pl", "ar", "vi",
        "ru", "hi", "id", "th", "tr", "uk", "da", "fi", "he", "ms", "no", "sv",
    ]

    /// 13 languages supported by both Cohere Transcribe 2.0 (FluidAudio) and Apple Translation.
    public static let cohereTranslationLanguages: [String] = [
        "en", "ko", "ja", "zh", "es", "fr", "de", "it", "pt", "nl", "pl", "ar", "vi",
    ]
}

/// Progress of `LocalModels.install`, delivered off the main thread (throttled to ~4 per second).
public struct InstallProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Checking files already on disk (only when there is a partial or unrecorded download).
        case checking
        case downloading
        /// All files verified; moving them into place.
        case finishing
    }
    public var phase: Phase
    /// Verified + received bytes of this install (files already verified on disk count as done).
    public var completedBytes: Int64
    public var totalBytes: Int64
    /// Files finished / total files.
    public var completedFiles: Int
    public var totalFiles: Int

    public init(phase: Phase, completedBytes: Int64, totalBytes: Int64, completedFiles: Int, totalFiles: Int) {
        self.phase = phase
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
    }

    public var fraction: Double { totalBytes > 0 ? min(1, Double(completedBytes) / Double(totalBytes)) : 0 }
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
    case insufficientDiskSpace(LocalModel, needed: Int64, available: Int64)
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
        case .insufficientDiskSpace(let m, let need, let have):
            let f = ByteCountFormatter()
            return "모델(\(m.rawValue))을 내려받을 디스크 공간이 부족합니다 (필요 \(f.string(fromByteCount: need)), 남은 공간 \(f.string(fromByteCount: have)))"
        case .translationNotInstalled(let f, let t):
            return "Apple 번역 언어팩(\(f)→\(t))이 설치되어 있지 않습니다."
        case .unsupportedLanguage(let l):
            return "지원하지 않는 언어: \(l)"
        }
    }
}

/// Language identifiers used across Maju: 25 Apple-Translation-compatible ISO 639-1 codes, or nil for auto.
enum LanguageCode {
    static let supported: Set<String> = Set(LocalModel.whisperTranslationLanguages)

    /// Normalizes BCP-47 tags ("en-US", "ko_KR", "zh-Hans", "nb-NO", "iw") to canonical 2-letter codes; anything else -> nil.
    static func normalize(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        var base = String(raw.prefix { $0 != "-" && $0 != "_" })
        if base == "nb" || base == "nn" { base = "no" }
        if base == "iw" { base = "he" }
        return supported.contains(base) ? base : nil
    }

    static func other(_ code: String, in pair: (String, String) = ("en", "ko")) -> String {
        code == pair.1 ? pair.0 : pair.1
    }

    static func writesWithoutSpaces(_ code: String) -> Bool {
        code == "ja" || code == "zh" || code == "th"
    }
}
