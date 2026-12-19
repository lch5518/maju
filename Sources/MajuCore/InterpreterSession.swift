import Foundation
import Observation
import Synchronization

public enum SessionError: LocalizedError, Equatable, Sendable {
    case missingKey
    case microphoneDenied
    case noInputDevice
    case modelNotInstalled(String)
    case engine(String)

    public var errorDescription: String? {
        switch self {
        case .missingKey:
            L("Gemini API 키가 필요합니다. 설정 › Gemini 에서 키를 저장하세요.",
              "A Gemini API key is required. Save your key in Settings › Gemini.")
        case .microphoneDenied:
            L("마이크 권한이 없습니다. 시스템 설정 › 개인정보 보호 및 보안 › 마이크에서 마주(Maju)를 허용하세요.",
              "Microphone access is denied. Enable Maju in System Settings › Privacy & Security › Microphone.")
        case .noInputDevice:
            L("사용할 수 있는 마이크가 없습니다.", "No microphone is available.")
        case .modelNotInstalled(let name):
            L("로컬 모델(\(name))이 설치되지 않았습니다. 설정 › 로컬 모델에서 내려받으세요.",
              "Local model (\(name)) is not installed. Download it in Settings › Local Models.")
        case .engine(let message):
            message
        }
    }
}

/// 오디오 펌프가 읽는 현재 엔진. 잠금으로 보호되어 범위 축소 시 즉시 비울 수 있습니다.
final class EngineSlot: Sendable {
    private let engine = Mutex<SpeechEngine?>(nil)
    var current: SpeechEngine? { engine.withLock { $0 } }
    func set(_ e: SpeechEngine?) { engine.withLock { $0 = e } }
}

/// 마이크 → 엔진 → 자막/번역/교정을 잇는 세션.
/// 시작·정지·모드 전환은 직렬화되고, 범위 축소(오디오 차단, 교정 끄기)는 큐를 기다리지 않고 즉시 적용됩니다.
@MainActor
@Observable
public final class InterpreterSession {
    public enum Phase: Equatable, Sendable { case idle, starting, running, stopping }

    public struct Dependencies {
        public var makeEngine: @MainActor (ProcessingMode) throws -> SpeechEngine
        public var translator: TextTranslator
        public var makeDecider: @MainActor () -> WordDeciding?
        public var audio: AudioInput
        public var gate: NetworkGate
        /// 진행형 번역의 시간 원천 (Live 미리보기 마감 2초). 테스트는 수동 시계를 넣습니다.
        public var translationTiming: TranslationScheduler.Timing

        public init(makeEngine: @escaping @MainActor (ProcessingMode) throws -> SpeechEngine,
                    translator: TextTranslator,
                    makeDecider: @escaping @MainActor () -> WordDeciding?,
                    audio: AudioInput,
                    gate: NetworkGate,
                    translationTiming: TranslationScheduler.Timing = .standard) {
            self.makeEngine = makeEngine
            self.translator = translator
            self.makeDecider = makeDecider
            self.audio = audio
            self.gate = gate
            self.translationTiming = translationTiming
        }
    }

    private enum Event: Sendable {
        case update(RecognitionUpdate)
        case status(EngineStatus)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var status: String?
    public private(set) var errorMessage: String?
    public private(set) var inputLevel: Float = 0
    public private(set) var mode: ProcessingMode
    public private(set) var decisionEnabled: Bool
    public private(set) var direction: Direction
    public private(set) var languagePair: LanguagePair
    public private(set) var deviceUID: String?
    /// 실제로 엔진이 돌고 있는 모드 (전환 중에는 nil).
    public private(set) var activeMode: ProcessingMode?

    public let store: CaptionStore
    public let corrections: CorrectionCoordinator
    public let translations: TranslationScheduler

    public var scope: NetworkScope { NetworkScope(mode: mode, decision: decisionEnabled) }
    public var isRunning: Bool { phase == .running || phase == .starting }

    @ObservationIgnored private let deps: Dependencies
    @ObservationIgnored private let slot = EngineSlot()
    @ObservationIgnored private var engine: SpeechEngine?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private var events: Task<Void, Never>?
    @ObservationIgnored private var continuation: AsyncStream<Event>.Continuation?
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var lastOp: Task<Void, Never>?
    @ObservationIgnored private var pumpID = 0
    @ObservationIgnored private var stopRequests = 0
    @ObservationIgnored private var localReloads = 0
    /// 진행 중인 시작 작업과 그 처리 모드 (로컬 모델을 불러오는 동안 정지·모델 전환 시 이 작업만 취소합니다).
    @ObservationIgnored private var startOp: (task: Task<Void, Never>, mode: ProcessingMode)?

    public init(dependencies: Dependencies, mode: ProcessingMode = .local, decisionEnabled: Bool = false,
                direction: Direction = .auto, languagePair: LanguagePair = .defaultPair,
                deviceUID: String? = nil, captionLimit: Int = 200) {
        self.deps = dependencies
        self.mode = mode
        self.direction = direction
        self.languagePair = languagePair
        self.deviceUID = deviceUID
        self.decisionEnabled = false
        let store = CaptionStore(limit: captionLimit)
        self.store = store
        self.corrections = CorrectionCoordinator(store: store, translator: dependencies.translator)
        self.translations = TranslationScheduler(store: store, translator: dependencies.translator,
                                                 timing: dependencies.translationTiming)
        dependencies.gate.set(audio: false, text: false)
        if decisionEnabled { setDecisionEnabled(true) }
    }

    // MARK: - 사용자 조작

    public func toggle() async {
        if isRunning { await stop() } else { await start() }
    }

    /// 시작합니다. 이 호출이 대기 → 통역 중으로 바꿨고 그사이 정지 요청이 없었으면 true
    /// (이미 시작했거나, 시작하지 못했거나, 시작 중에 정지를 눌렀으면 false).
    @discardableResult
    public func start() async -> Bool {
        let stops = stopRequests
        let reloads = localReloads
        var started = false
        await serialized(start: mode) { [self] in
            guard phase == .idle else { return }
            phase = .starting
            errorMessage = nil
            status = nil
            do {
                try await startEngine()
                try Task.checkCancellation()
                let stream = try await deps.audio.start(deviceUID: deviceUID)
                startPump(stream)
                phase = .running
                started = true
            } catch {
                // 로컬 모델 전환으로 대체된 시작: 오류 표시나 teardown 없이 뒤따르는 reloadLocalEngine 에 넘김.
                if error is CancellationError && reloads != localReloads { return }
                // 정지를 눌러 취소한 시작(모델 불러오는 중)은 오류가 아닙니다.
                if !(error is CancellationError && stops != stopRequests) {
                    errorMessage = Self.describe(error)
                }
                await teardown()
            }
        }
        return started && stops == stopRequests
    }

    public func stop() async {
        stopRequests += 1
        // 즉시: 오디오 전송 중단.
        slot.set(nil)
        deps.gate.setAudio(false)
        // 로컬 모델을 불러오는 중이면 기다리지 않고 시작을 취소합니다 (불러오기는 뒤에서 끝나 다음 시작에 쓰임).
        // Gemini Live 의 연결 시작은 이전처럼 끝날 때까지 기다린 뒤 정지합니다.
        if phase == .starting, let op = startOp, op.mode == .local { op.task.cancel() }
        await serialized { [self] in
            guard phase != .idle else { return }
            await teardown()
        }
    }

    /// 처리 엔진 전환. 실행 중이면 이전 엔진을 멈추고 새 엔진을 시작합니다.
    /// Live 에서 로컬로 바꾸면 오디오 전송은 이 호출 안에서 즉시 막힙니다.
    public func setMode(_ newMode: ProcessingMode) async {
        guard newMode != mode else { return }
        mode = newMode
        if newMode != .live {
            deps.gate.setAudio(false)
            if slot.current?.mode == .live { slot.set(nil) }
        }
        await serialized { [self] in
            guard phase == .running, activeMode != mode else { return }
            await stopEngine()
            do {
                try await startEngine()
            } catch {
                errorMessage = Self.describe(error)
                await teardown()
            }
        }
    }

    /// 로컬 모델 변경: 로컬 엔진이 실행 중(또는 시작 중)이면 이전 모델을 멈춰 메모리를 비운 뒤
    /// 새로 선택한 모델로 다시 시작합니다. 대기 중이거나 Gemini Live 중에는 아무것도 하지 않습니다.
    public func reloadLocalEngine() async {
        guard mode == .local, phase == .running || phase == .starting else { return }
        localReloads += 1
        let myReload = localReloads
        let stops = stopRequests
        // 이미 다른 로컬 모델을 불러오는 중이면 기다리지 않고 이전 로드를 취소합니다.
        if phase == .starting, let op = startOp, op.mode == .local { op.task.cancel() }
        await serialized(start: .local) { [self] in
            guard stops == stopRequests, myReload == localReloads else { return }
            guard phase == .running || phase == .starting else { return }
            guard mode == .local else {
                // 대기 중에 Gemini Live 로 바뀐 경우: setMode(.live)가 이어서 시작하도록 상태만 복구.
                if phase == .starting {
                    if pump != nil { phase = .running } else { await teardown() }
                }
                return
            }
            phase = .starting
            errorMessage = nil
            status = nil
            await stopEngine()
            guard stops == stopRequests, myReload == localReloads else { return }
            guard mode == .local else {
                if pump != nil { phase = .running } else { await teardown() }
                return
            }
            do {
                try await startEngine()
                try Task.checkCancellation()
                guard stops == stopRequests, myReload == localReloads else { return }
                if pump == nil {
                    let stream = try await deps.audio.start(deviceUID: deviceUID)
                    startPump(stream)
                }
                phase = .running
            } catch {
                // 더 새로운 로컬 모델 선택에 의해 취소된 경우: 오류·teardown 없이 다음 reload 에 넘김.
                if error is CancellationError && myReload != localReloads { return }
                // 정지를 눌러 취소한 경우는 오류가 아닙니다.
                if !(error is CancellationError && stops != stopRequests) {
                    errorMessage = Self.describe(error)
                }
                await teardown()
            }
        }
    }

    /// 교정(Decision) 토글. 끄면 같은 호출 안에서 텍스트 전송이 막히고 진행 중 작업이 취소됩니다.
    public func setDecisionEnabled(_ on: Bool) {
        if !on {
            deps.gate.setText(false)
            corrections.setEnabled(false)
            corrections.setDecider(nil)
            decisionEnabled = false
            return
        }
        guard let decider = deps.makeDecider() else {
            errorMessage = SessionError.missingKey.errorDescription
            decisionEnabled = false
            return
        }
        corrections.setDecider(decider)
        corrections.setEnabled(true)
        deps.gate.setText(true)
        decisionEnabled = true
        if errorMessage == SessionError.missingKey.errorDescription { errorMessage = nil }
    }

    public func setDirection(_ newDirection: Direction) async {
        guard newDirection != direction else { return }
        direction = newDirection
        if let engine { await engine.setLanguage(newDirection.sourceLanguage(in: languagePair), pair: languagePair) }
    }

    /// 통역 언어 쌍 변경. 실행 중이면 엔진의 대상 언어를 즉시 갱신합니다.
    public func setLanguagePair(_ newPair: LanguagePair) async {
        guard newPair != languagePair else { return }
        languagePair = newPair
        if let engine { await engine.setLanguage(direction.sourceLanguage(in: newPair), pair: newPair) }
    }

    /// 입력 장치 변경. 실행 중이면 캡처만 다시 시작합니다 (엔진은 유지).
    public func setDevice(_ uid: String?) async {
        guard uid != deviceUID else { return }
        deviceUID = uid
        await serialized { [self] in
            guard phase == .running else { return }
            pump?.cancel()
            deps.audio.stop()
            do {
                let stream = try await deps.audio.start(deviceUID: deviceUID)
                startPump(stream)
            } catch {
                errorMessage = Self.describe(error)
                await teardown()
            }
        }
    }

    public func clearCaptions() {
        corrections.cancelAll()
        translations.cancelAll()
        store.clear()
    }

    public func dismissError() { errorMessage = nil }

    /// 사전 변경 반영.
    public func setDictionary(_ entries: [DictionaryEntry]) {
        corrections.dictionary = entries
    }

    /// 키가 바뀌거나 삭제되었을 때: 교정을 다시 구성하고, 키가 없으면 교정을 끕니다.
    public func credentialsChanged() {
        guard decisionEnabled else { return }
        if let decider = deps.makeDecider() {
            corrections.setDecider(decider)
            corrections.setEnabled(true)
        } else {
            setDecisionEnabled(false)
        }
    }

    /// 외부(캡처)에서 보고하는 상태 문구.
    public func report(status: String) { self.status = status }

    // MARK: - 내부

    private func serialized(start mode: ProcessingMode? = nil, _ op: @escaping @MainActor () async -> Void) async {
        let previous = lastOp
        let task = Task { @MainActor in
            await previous?.value
            await op()
        }
        lastOp = task
        if let mode { startOp = (task, mode) }
        await task.value
        if let mode, startOp?.task == task, startOp?.mode == mode { startOp = nil }
    }

    private func startEngine() async throws {
        epoch += 1
        let myEpoch = epoch
        let engineMode = mode
        let engine = try deps.makeEngine(engineMode)
        let (stream, continuation) = AsyncStream<Event>.makeStream(bufferingPolicy: .unbounded)
        self.continuation = continuation
        events = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { return }
                self.handle(event, epoch: myEpoch, engineMode: engineMode)
            }
        }
        deps.gate.setAudio(engineMode == .live)
        do {
            try await engine.start(language: direction.sourceLanguage(in: languagePair),
                                   pair: languagePair,
                                   onUpdate: { continuation.yield(.update($0)) },
                                   onStatus: { continuation.yield(.status($0)) })
        } catch {
            deps.gate.setAudio(false)
            continuation.finish()
            self.continuation = nil
            events?.cancel()
            events = nil
            throw error
        }
        // 시작 대기 중에 모드가 바뀌었으면 다음 직렬 작업이 정리합니다.
        if mode != engineMode { deps.gate.setAudio(false) }
        self.engine = engine
        activeMode = engineMode
        if mode == engineMode { slot.set(engine) }
    }

    private func stopEngine() async {
        slot.set(nil)
        deps.gate.setAudio(false)
        let engine = self.engine
        self.engine = nil
        activeMode = nil
        await engine?.stop()               // 마지막 최종 결과가 이벤트로 들어올 수 있음
        continuation?.finish()
        continuation = nil
        await events?.value                // 남은 이벤트를 순서대로 처리
        events = nil
        translations.stopPreviews()        // 최종 줄의 권위 번역은 계속, 미리보기·마감만 멈춤
    }

    private func teardown() async {
        phase = .stopping
        slot.set(nil)
        deps.gate.setAudio(false)
        pump?.cancel()
        pump = nil
        deps.audio.stop()
        await stopEngine()
        inputLevel = 0
        phase = .idle
    }

    private func startPump(_ stream: AsyncStream<AudioChunk>) {
        let slot = self.slot
        pumpID += 1
        let myPump = pumpID
        pump = Task.detached(priority: .userInitiated) { [weak self] in
            var tick = 0
            for await chunk in stream {
                if Task.isCancelled { break }
                if let engine = slot.current {
                    await engine.push(chunk.samples)
                }
                tick &+= 1
                if tick % 2 == 0 {
                    let level = chunk.level
                    Task { @MainActor [weak self] in self?.inputLevel = level }
                }
            }
            // 정지·장치 변경으로 취소된 경우가 아니라면 입력이 예기치 않게 끝난 것.
            if !Task.isCancelled {
                Task { @MainActor [weak self] in self?.inputEnded(pump: myPump) }
            }
        }
    }

    private func inputEnded(pump id: Int) {
        guard id == pumpID, phase == .running else { return }
        errorMessage = L("마이크 입력이 끊겼습니다. 장치를 확인한 뒤 다시 시작하세요.",
                         "Microphone input was interrupted. Check your device and start again.")
        Task { await self.stopAfterFailure(epoch: epoch) }
    }

    /// 엔진의 종료 실패(재연결 소진 등) 또는 입력 중단: 입력을 즉시 막고 대기 상태로 돌아가 바로 다시 시작할 수 있게 합니다.
    private func stopAfterFailure(epoch failedEpoch: Int) async {
        guard failedEpoch == epoch else { return }
        slot.set(nil)
        deps.gate.setAudio(false)
        await serialized { [self] in
            guard failedEpoch == epoch, phase != .idle else { return }
            await teardown()
        }
    }

    private func handle(_ event: Event, epoch myEpoch: Int, engineMode: ProcessingMode) {
        guard myEpoch == epoch else { return }
        switch event {
        case .status(let s):
            status = s.message
            if s.isFailure, phase == .running {
                errorMessage = s.message
                Task { await self.stopAfterFailure(epoch: myEpoch) }
            }
        case .update(let u):
            let result = store.apply(u, engine: engineMode,
                                     fixedLanguage: direction.sourceLanguage(in: languagePair),
                                     pair: languagePair)
            guard result.outcome != .ignored else { return }
            translations.handle(u.id, result)
            if let c = store.caption(u.id), c.isFinal, result.becameFinal || result.sourceChanged {
                corrections.finalized(u.id)
            }
        }
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? SessionError { return e.errorDescription ?? L("오류", "Error") }
        if let e = error as? LocalizedError, let d = e.errorDescription { return d }
        return L("시작하지 못했습니다: \(error.localizedDescription)",
                 "Could not start: \(error.localizedDescription)")
    }
}
