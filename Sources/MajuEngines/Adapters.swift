import Foundation
import GeminiBridge
import LocalKit
import MajuCore
import Synchronization

// LocalKit / GeminiBridge 공개 인터페이스를 MajuCore 프로토콜에 연결합니다.
// 네트워크로 나가는 경로(LiveInterpreter.push, WordDecision.choose)는 전송 직전에 NetworkGate 를 확인합니다.

/// 로컬 음성 인식 (Whisper 또는 Cohere Transcribe, 네트워크 없음).
public final class LocalEngineAdapter: SpeechEngine {
    public let mode: ProcessingMode = .local
    public let model: LocalModel
    private let recognizer: LocalRecognizer

    public init(model: LocalModel, segmentation: LocalRecognizer.TurnSegmentation = .conversational) {
        self.model = model
        self.recognizer = LocalRecognizer(segmentation: segmentation)
    }

    public func start(language: String?,
                      onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                      onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        try await start(language: language, pair: .defaultPair, onUpdate: onUpdate, onStatus: onStatus)
    }

    public func start(language: String?, pair: LanguagePair,
                      onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                      onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        let info = LocalModelInfo(model)
        guard LocalModels.installed(model) else {
            throw SessionError.modelNotInstalled(info.title)
        }
        onStatus(EngineStatus(info.loadingStatus))
        do {
            try await recognizer.start(model: model, language: language, pair: (pair.first, pair.second)) { u in
                onUpdate(RecognitionUpdate(id: u.id, source: u.source, translation: nil,
                                           language: u.language, isFinal: u.isFinal))
            }
        } catch let error as LocalKitError {
            throw SessionError.engine(EngineErrorText.describe(error))
        }
        onStatus(EngineStatus(L("이 Mac 에서 인식 중 · \(info.shortTitle)",
                                "Recognizing on this Mac · \(info.shortTitle)")))
    }

    public func push(_ samples: [Float]) async { await recognizer.push(samples) }
    public func setLanguage(_ language: String?) async { await recognizer.setLanguage(language) }
    public func setLanguage(_ language: String?, pair: LanguagePair) async {
        await recognizer.setLanguages(fixed: language, pair: (pair.first, pair.second))
    }
    public func stop() async { await recognizer.stop() }

    /// 이번(또는 마지막) 세션의 인식 계수 (내용 없음 · 측정용).
    public func diagnostics() async -> LocalRecognizer.Diagnostics { await recognizer.diagnostics }
}

/// Gemini Live (음성이 Google 로 전송됨).
public final class LiveEngineAdapter: SpeechEngine {
    public let mode: ProcessingMode = .live
    private let interpreter = LiveInterpreter()
    private let key: String
    private let gate: NetworkGate
    private let activePair = Mutex<LanguagePair>(.defaultPair)

    public init(key: String, gate: NetworkGate) {
        self.key = key
        self.gate = gate
    }

    public func start(language: String?,
                      onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                      onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        try await start(language: language, pair: .defaultPair, onUpdate: onUpdate, onStatus: onStatus)
    }

    public func start(language: String?, pair: LanguagePair,
                      onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                      onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        guard gate.allowsAudio else { throw ScopeRestricted() }
        activePair.withLock { $0 = pair }
        do {
            try await interpreter.start(key: key, language: language, pair: (pair.first, pair.second), onUpdate: { u in
                onUpdate(RecognitionUpdate(id: u.id, source: u.source, translation: u.translation,
                                           language: u.language, isFinal: u.isFinal))
            }, onStatusChange: { [weak self] status in
                // 재연결 소진 등 종료 실패만 실패로 전달 (사용자 정지의 .stopped 는 실패 아님).
                let failed: Bool = if case .failed = status { true } else { false }
                let currentPair = self?.activePair.withLock { $0 } ?? pair
                onStatus(EngineStatus(EngineErrorText.describe(status, pair: currentPair), isFailure: failed))
            })
        } catch let error as GeminiBridgeError {
            throw SessionError.engine(EngineErrorText.describe(error))
        }
    }

    public func push(_ samples: [Float]) async {
        // 범위가 줄어든 직후 도착한 조각은 보내지 않습니다.
        guard gate.allowsAudio else { return }
        await interpreter.push(samples)
    }

    public func setLanguage(_ language: String?) async { await interpreter.setLanguage(language) }
    public func setLanguage(_ language: String?, pair: LanguagePair) async {
        activePair.withLock { $0 = pair }
        await interpreter.setLanguages(fixed: language, pair: (pair.first, pair.second))
    }
    public func stop() async { await interpreter.stop() }
}

/// Apple 번역 (기기 내, 네트워크 없음).
public struct MacTranslatorAdapter: TextTranslator {
    public init() {}
    public func translate(_ text: String, from: String, to: String) async throws -> String {
        try await MacTranslator.translate(text, from: from, to: to)
    }
}

/// Gemini Decision (교정용 텍스트만 전송). 끄기·취소 시 전송 직전에 거부합니다.
public struct GeminiDecider: WordDeciding {
    private let key: String
    private let gate: NetworkGate

    public init(key: String, gate: NetworkGate) {
        self.key = key
        self.gate = gate
    }

    public func choose(context: String, original: String, replacements: [String]) async throws -> String? {
        try Task.checkCancellation()
        guard gate.allowsText else { throw ScopeRestricted() }
        let answer = try await WordDecision.choose(key: key, context: context, original: original,
                                                   replacements: replacements)
        try Task.checkCancellation()
        guard gate.allowsText else { throw ScopeRestricted() }
        return answer
    }
}

/// 로컬 모델 표시 정보. 크기는 실제 내려받는 파일 합계(고정된 카탈로그)에서 계산합니다.
public struct LocalModelInfo: Sendable, Identifiable {
    public let model: LocalModel
    public init(_ model: LocalModel) { self.model = model }
    public var id: String { model.rawValue }

    public var title: String { title(in: AppLanguage.active) }

    public func title(in lang: AppLanguage) -> String {
        switch model {
        case .turbo: "Whisper large-v3-turbo"
        case .q5: lang.t("Whisper large-v3-turbo q5 (양자화)", "Whisper large-v3-turbo q5 (Quantized)")
        case .cohereNano: "Cohere Transcribe 2.0 Nano"
        case .cohere2B: "Cohere Transcribe 2.0 (2B)"
        }
    }

    /// 상태 줄 등 좁은 자리용.
    public var shortTitle: String {
        switch model {
        case .turbo: "Whisper turbo"
        case .q5: "Whisper turbo q5"
        case .cohereNano: "Cohere Nano"
        case .cohere2B: "Cohere 2B"
        }
    }

    /// 실행 방식.
    public var runtime: String {
        switch model.family {
        case .whisper: "whisper.cpp · Metal GPU"
        case .cohere: "Core ML · Neural Engine"
        }
    }

    /// 내려받기 크기 (예: "1.62 GB", "530 MB").
    public var downloadSize: String { Self.size(model.downloadBytes) }

    /// 이 모델이 로컬 통역(ASR ∩ Apple 번역)으로 지원하는 언어 코드 목록.
    public var supportedLanguages: [String] { model.supportedLanguages }
    public var languageCount: Int { model.supportedLanguages.count }

    /// 사실만 적습니다 (정확도 우열은 표본이 작아 단정하지 않음 — README·docs/COHERE.md 측정 참고).
    /// 2B 는 매개변수 수이며 파일 크기가 아닙니다 (FP16 가중치 내려받기는 4.26 GB).
    public var detail: String { detail(in: AppLanguage.active) }

    public func detail(in lang: AppLanguage) -> String {
        switch model {
        case .turbo:
            lang.t("기본값 · \(languageCount)개 언어 · \(runtime) · 전체 정밀도(F16) · 내려받기 \(downloadSize)",
                   "Default · \(languageCount) languages · \(runtime) · Full precision (F16) · \(downloadSize) download")
        case .q5:
            lang.t("\(languageCount)개 언어 · \(runtime) · q5_0 양자화 · 내려받기 \(downloadSize) · 메모리 약 1 GB 절약",
                   "\(languageCount) languages · \(runtime) · q5_0 quantized · \(downloadSize) download · Saves ~1 GB RAM")
        case .cohereNano:
            lang.t("\(languageCount)개 언어 · \(runtime) · 매개변수 450M · INT8 인코더 + FP16 디코더 · 내려받기 \(downloadSize)",
                   "\(languageCount) languages · \(runtime) · 450M params · INT8 encoder + FP16 decoder · \(downloadSize) download")
        case .cohere2B:
            lang.t("\(languageCount)개 언어 · \(runtime) · 매개변수 2B · FP16 · 내려받기 \(downloadSize) · 처음 불러오기는 수십 초",
                   "\(languageCount) languages · \(runtime) · 2B params · FP16 · \(downloadSize) download · First load takes ~30–60s")
        }
    }

    /// 시작할 때 모델을 불러오는 동안의 상태 문구.
    public var loadingStatus: String { loadingStatus(in: AppLanguage.active) }

    public func loadingStatus(in lang: AppLanguage) -> String {
        switch model {
        case .cohere2B:
            lang.t("\(shortTitle) 불러오는 중… (처음에는 수십 초, 정지로 취소)",
                   "Loading \(shortTitle)… (first load takes ~30–60s; press Stop to cancel)")
        default:
            lang.t("\(shortTitle) 불러오는 중…", "Loading \(shortTitle)…")
        }
    }

    public static func size(_ bytes: Int64) -> String {
        let b = Double(bytes)
        if b >= 1e9 { return String(format: "%.2f GB", b / 1e9) }
        if b >= 1e6 { return String(format: "%.0f MB", b / 1e6) }
        return String(format: "%.0f KB", b / 1e3)
    }

    public static let `default` = LocalModel.turbo
}

/// 하위 패키지(LocalKit / GeminiBridge)의 오류와 상태를 현재 앱 언어로 표현합니다.
public enum EngineErrorText {
    public static func describe(_ error: Error, lang: AppLanguage = AppLanguage.active) -> String {
        if let e = error as? LocalKitError { return describe(e, lang: lang) }
        if let e = error as? GeminiBridgeError { return describe(e, lang: lang) }
        return error.localizedDescription
    }

    public static func describe(_ error: LocalKitError, lang: AppLanguage = AppLanguage.active) -> String {
        guard lang == .en else { return error.errorDescription ?? error.localizedDescription }
        switch error {
        case .modelNotInstalled(let m):
            return "Local model (\(m.rawValue)) is not installed. Download it first."
        case .modelLoadFailed(let m, let why):
            return "Failed to load local model (\(m.rawValue)): \(why)"
        case .metalUnavailable(let why):
            return "Metal GPU is unavailable: \(why)"
        case .downloadFailed(let m, let why):
            return "Failed to download model (\(m.rawValue)): \(why)"
        case .digestMismatch(let m, let e, let a):
            return "Model (\(m.rawValue)) SHA-256 mismatch (expected \(e), got \(a))"
        case .sizeMismatch(let m, let e, let a):
            return "Model (\(m.rawValue)) size mismatch (expected \(e), got \(a))"
        case .insufficientDiskSpace(let m, let need, let have):
            let f = ByteCountFormatter()
            return "Not enough disk space for model (\(m.rawValue)) (need \(f.string(fromByteCount: need)), available \(f.string(fromByteCount: have)))"
        case .translationNotInstalled(let f, let t):
            return "Apple Translation language pack (\(f)→\(t)) is not installed."
        case .unsupportedLanguage(let l):
            return "Unsupported language: \(l)"
        }
    }

    public static func describe(_ error: GeminiBridgeError, lang: AppLanguage = AppLanguage.active) -> String {
        guard lang == .en else { return error.errorDescription ?? error.localizedDescription }
        switch error {
        case .missingKey: return "Gemini API key is missing."
        case .alreadyRunning: return "Live interpretation is already running."
        case .invalidEndpoint: return "Invalid Gemini endpoint URL."
        case .authenticationFailed: return "API key was rejected."
        case .quotaExceeded: return "Gemini quota exceeded."
        case .invalidRequest(let code): return "Request rejected (\(code ?? "invalid"))."
        case .httpStatus(let status, let code):
            return code.map { "Server error \(status) (\($0))." } ?? "Server error \(status)."
        case .closed(let code, let reason):
            return reason.map { "Connection closed (\(code): \($0))." } ?? "Connection closed (\(code))."
        case .connectionFailed(let reason):
            return "Network connection failed: \(translateTransportReason(reason))"
        case .setupTimedOut: return "Gemini session setup timed out."
        case .timedOut: return "Gemini response timed out."
        case .invalidResponse: return "Could not parse Gemini response."
        case .reconnectExhausted: return "All reconnection attempts failed."
        case .cancelled: return "Request cancelled."
        }
    }

    public static func describe(_ status: LiveStatus, pair: LanguagePair = .defaultPair,
                                lang: AppLanguage = AppLanguage.active) -> String {
        let dir = directionLabel(statusDirection(status), pair: pair, lang: lang)
        if lang == .ko {
            switch status {
            case .connecting: return "Gemini Live 연결 중…"
            case .live: return "실시간 통역 중 (\(dir))"
            case .reconnecting(let attempt, let maxAttempts, let reason):
                return "연결 끊김 — 재연결 중 (\(attempt)/\(maxAttempts)): \(reason)"
            case .resumed(_, let sessionKept):
                return sessionKept ? "재연결됨 — 세션 이어서 통역 중 (\(dir))" : "재연결됨 — 새 세션으로 통역 중 (\(dir))"
            case .handover: return "서버 세션 교체 중…"
            case .directionChanged: return "통역 방향 변경: \(dir)"
            case .audioDropped(let seconds):
                return String(format: "네트워크 지연으로 오디오 %.1f초를 건너뛰었습니다", seconds)
            case .stopped: return "통역 중지됨"
            case .failed(let reason): return "연결 실패: \(reason)"
            }
        }
        switch status {
        case .connecting:
            return "Connecting to Gemini Live…"
        case .live:
            return "Live interpreting (\(dir))"
        case .reconnecting(let attempt, let maxAttempts, let reason):
            return "Disconnected — reconnecting (\(attempt)/\(maxAttempts)): \(translateLiveReason(reason))"
        case .resumed(_, let sessionKept):
            return sessionKept
                ? "Reconnected — resumed session (\(dir))"
                : "Reconnected — new session (\(dir))"
        case .handover:
            return "Handing over server session…"
        case .directionChanged:
            return "Direction changed: \(dir)"
        case .audioDropped(let seconds):
            return String(format: "Skipped %.1fs of audio due to network delay", seconds)
        case .stopped:
            return "Interpretation stopped"
        case .failed(let reason):
            return "Connection failed: \(translateLiveReason(reason))"
        }
    }

    private static func statusDirection(_ status: LiveStatus) -> String? {
        switch status {
        case .live(let d), .resumed(let d, _), .directionChanged(let d): d
        default: nil
        }
    }

    private static func directionLabel(_ code: String?, pair: LanguagePair, lang: AppLanguage) -> String {
        if let code = Lang.canonical(code) {
            let target = pair.other(than: code)
            return "\(Lang.displayName(code, lang: lang)) → \(Lang.displayName(target, lang: lang))"
        }
        let a = Lang.displayName(pair.first, lang: lang)
        let b = Lang.displayName(pair.second, lang: lang)
        return lang.t("자동: \(a)↔\(b)", "Auto \(a)↔\(b)")
    }

    private static func translateTransportReason(_ reason: String) -> String {
        switch reason {
        case "인터넷에 연결되어 있지 않습니다": "Not connected to the internet"
        case "연결 시간 초과": "Connection timed out"
        case "호스트를 찾을 수 없습니다": "Host not found"
        case "호스트에 연결할 수 없습니다": "Could not connect to host"
        case "네트워크 연결이 끊겼습니다": "Network connection lost"
        case "보안 연결 실패": "Secure connection failed"
        case "취소됨": "Cancelled"
        default: reason
        }
    }

    private static func translateLiveReason(_ reason: String) -> String {
        switch reason {
        case "Gemini API 키가 없습니다.": return "Gemini API key is missing."
        case "이미 실시간 통역이 실행 중입니다.": return "Live interpretation is already running."
        case "Gemini 엔드포인트 주소가 올바르지 않습니다.": return "Invalid Gemini endpoint URL."
        case "API 키가 거부되었습니다.": return "API key was rejected."
        case "Gemini 사용 한도를 초과했습니다.": return "Gemini quota exceeded."
        case "Gemini 세션 설정 응답이 없습니다.": return "Gemini session setup timed out."
        case "Gemini 응답 시간이 초과되었습니다.": return "Gemini response timed out."
        case "Gemini 응답 형식을 해석할 수 없습니다.": return "Could not parse Gemini response."
        case "재연결 시도가 모두 실패했습니다.": return "All reconnection attempts failed."
        case "요청이 취소되었습니다.": return "Request cancelled."
        case "오류": return "Error"
        default:
            if reason.hasPrefix("네트워크 연결 실패: ") {
                let tail = String(reason.dropFirst("네트워크 연결 실패: ".count))
                return "Network connection failed: \(translateTransportReason(tail))"
            }
            if reason.hasPrefix("연결이 닫혔습니다 ") {
                return "Connection closed " + reason.dropFirst("연결이 닫혔습니다 ".count)
            }
            if reason.hasPrefix("서버 오류 ") {
                return "Server error " + reason.dropFirst("서버 오류 ".count)
            }
            if reason.hasPrefix("요청이 거부되었습니다 ") {
                return "Request rejected " + reason.dropFirst("요청이 거부되었습니다 ".count)
            }
            return reason
        }
    }
}

public enum EngineFactory {
    /// 세션 의존성을 실제 엔진으로 구성합니다.
    @MainActor
    public static func dependencies(audio: AudioInput, gate: NetworkGate,
                                    localModel: @escaping @MainActor () -> LocalModel,
                                    key: @escaping @MainActor () -> String?) -> InterpreterSession.Dependencies {
        InterpreterSession.Dependencies(
            makeEngine: { mode in
                switch mode {
                case .local:
                    return LocalEngineAdapter(model: localModel())
                case .live:
                    guard let k = key() else { throw SessionError.missingKey }
                    return LiveEngineAdapter(key: k, gate: gate)
                }
            },
            translator: MacTranslatorAdapter(),
            makeDecider: {
                guard let k = key() else { return nil }
                return GeminiDecider(key: k, gate: gate)
            },
            audio: audio,
            gate: gate
        )
    }
}
