import Foundation
import Synchronization

/// 16 kHz 모노 Float32 오디오 조각 (하나의 마이크 스트림에서 순서대로).
public struct AudioChunk: Sendable {
    public var samples: [Float]
    /// 0...1 RMS 입력 레벨 (UI 레벨 미터용, 저장하지 않음).
    public var level: Float

    public init(samples: [Float], level: Float? = nil) {
        self.samples = samples
        self.level = level ?? AudioChunk.rms(samples)
    }

    public static func rms(_ s: [Float]) -> Float {
        guard !s.isEmpty else { return 0 }
        var sum: Float = 0
        for v in s { sum += v * v }
        return min(1, (sum / Float(s.count)).squareRoot())
    }
}

/// 엔진 상태 문구. `isFailure` 는 재연결을 모두 소진한 등 더 이상 동작하지 않는 종료 실패입니다
/// (사용자가 정지해서 끝난 경우는 실패가 아님).
public struct EngineStatus: Sendable, Equatable {
    public var message: String
    public var isFailure: Bool

    public init(_ message: String, isFailure: Bool = false) {
        self.message = message
        self.isFailure = isFailure
    }
}

/// 음성 인식(+번역) 엔진. LocalRecognizer / LiveInterpreter 가 어댑터로 구현합니다.
public protocol SpeechEngine: AnyObject, Sendable {
    var mode: ProcessingMode { get }
    func start(language: String?,
               onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws
    func start(language: String?, pair: LanguagePair,
               onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws
    func push(_ samples: [Float]) async
    func setLanguage(_ language: String?) async
    func setLanguage(_ language: String?, pair: LanguagePair) async
    func stop() async
}

public extension SpeechEngine {
    func start(language: String?, pair: LanguagePair,
               onUpdate: @escaping @Sendable (RecognitionUpdate) -> Void,
               onStatus: @escaping @Sendable (EngineStatus) -> Void) async throws {
        try await start(language: language, onUpdate: onUpdate, onStatus: onStatus)
    }

    func setLanguage(_ language: String?, pair: LanguagePair) async {
        await setLanguage(language)
    }
}

/// 로컬 번역기 (Apple Translation, MacTranslator).
public protocol TextTranslator: Sendable {
    func translate(_ text: String, from: String, to: String) async throws -> String
}

/// Gemini Decision: 후보 중 채택된 표준형 하나 또는 기권(nil).
public protocol WordDeciding: Sendable {
    func choose(context: String, original: String, replacements: [String]) async throws -> String?
}

/// 마이크 입력. 시작하면 순서가 보장된 청크 스트림을 돌려줍니다.
@MainActor
public protocol AudioInput: AnyObject {
    func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk>
    func stop()
}

/// 네트워크 경계 직전의 동기 차단기. 범위를 좁히면 즉시(같은 호출 안에서) 이후 전송이 막힙니다.
/// 어댑터는 실제 전송 직전에 항상 이 값을 확인합니다.
public final class NetworkGate: Sendable {
    private struct State { var audio = false; var text = false }
    private let state = Mutex(State())

    public init() {}

    public var allowsAudio: Bool { state.withLock { $0.audio } }
    public var allowsText: Bool { state.withLock { $0.text } }

    public func set(audio: Bool, text: Bool) {
        state.withLock { $0 = State(audio: audio, text: text) }
    }

    public func setAudio(_ on: Bool) { state.withLock { $0.audio = on } }
    public func setText(_ on: Bool) { state.withLock { $0.text = on } }
}

/// 범위 제한으로 전송이 거부되었을 때.
public struct ScopeRestricted: Error, Sendable {
    public init() {}
}
