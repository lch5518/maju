import Foundation
import GeminiBridge
import LocalKit
import MaruCore

// LocalKit / GeminiBridge 공개 인터페이스를 MaruCore 프로토콜에 연결합니다.
// 네트워크로 나가는 경로(LiveInterpreter.push, WordDecision.choose)는 전송 직전에 NetworkGate 를 확인합니다.

/// 로컬 Whisper 인식 (네트워크 없음).
public final class LocalEngineAdapter: SpeechEngine {
    public let mode: ProcessingMode = .local
    public let model: LocalModel
    private let recognizer = LocalRecognizer()

    public init(model: LocalModel) {
        self.model = model
    }

    public func start(language: String?,
                      onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                      onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        guard LocalModels.installed(model) else {
            throw SessionError.modelNotInstalled(LocalModelInfo(model).title)
        }
        onStatus(EngineStatus("로컬 모델 불러오는 중…"))
        try await recognizer.start(model: model, language: language) { u in
            onUpdate(RecognitionUpdate(id: u.id, source: u.source, translation: nil,
                                       language: u.language, isFinal: u.isFinal))
        }
        onStatus(EngineStatus("이 Mac 에서 인식 중"))
    }

    public func push(_ samples: [Float]) async { await recognizer.push(samples) }
    public func setLanguage(_ language: String?) async { await recognizer.setLanguage(language) }
    public func stop() async { await recognizer.stop() }
}

/// Gemini Live (음성이 Google 로 전송됨).
public final class LiveEngineAdapter: SpeechEngine {
    public let mode: ProcessingMode = .live
    private let interpreter = LiveInterpreter()
    private let key: String
    private let gate: NetworkGate

    public init(key: String, gate: NetworkGate) {
        self.key = key
        self.gate = gate
    }

    public func start(language: String?,
                      onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
                      onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        guard gate.allowsAudio else { throw ScopeRestricted() }
        try await interpreter.start(key: key, language: language, onUpdate: { u in
            onUpdate(RecognitionUpdate(id: u.id, source: u.source, translation: u.translation,
                                       language: u.language, isFinal: u.isFinal))
        }, onStatusChange: { status in
            // 재연결 소진 등 종료 실패만 실패로 전달 (사용자 정지의 .stopped 는 실패 아님).
            let failed: Bool = if case .failed = status { true } else { false }
            onStatus(EngineStatus(status.description, isFailure: failed))
        })
    }

    public func push(_ samples: [Float]) async {
        // 범위가 줄어든 직후 도착한 조각은 보내지 않습니다.
        guard gate.allowsAudio else { return }
        await interpreter.push(samples)
    }

    public func setLanguage(_ language: String?) async { await interpreter.setLanguage(language) }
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

/// 로컬 모델 표시 정보.
public struct LocalModelInfo: Sendable, Identifiable {
    public let model: LocalModel
    public init(_ model: LocalModel) { self.model = model }
    public var id: String { model.rawValue }

    public var title: String {
        switch model {
        case .turbo: "Whisper large-v3-turbo"
        case .q5: "Whisper large-v3-turbo q5 (양자화)"
        }
    }

    /// 사실만 적습니다 (정확도 우열은 표본이 작아 단정하지 않음 — README·docs/LOCAL.md 측정 참고).
    public var detail: String {
        switch model {
        case .turbo: "기본값 · 전체 정밀도(F16) · 1.62 GB"
        case .q5: "q5_0 양자화 · 574 MB · 이 Mac 측정에서 지연이 조금 짧음"
        }
    }

    public static let `default` = LocalModel.turbo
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
