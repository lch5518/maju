import AppKit
import Foundation
import LocalKit
import MaruCapture
import MaruCore
import MaruEngines
import Observation
import Translation

/// 저장되는 설정 (대화 내용은 저장하지 않음).
@MainActor
enum Preferences {
    private static var d: UserDefaults { .standard }

    static var mode: ProcessingMode {
        get { ProcessingMode(rawValue: d.string(forKey: "mode") ?? "") ?? .local }
        set { d.set(newValue.rawValue, forKey: "mode") }
    }
    static var decision: Bool {
        get { d.bool(forKey: "decision") }
        set { d.set(newValue, forKey: "decision") }
    }
    static var direction: Direction {
        get { Direction(rawValue: d.string(forKey: "direction") ?? "") ?? .auto }
        set { d.set(newValue.rawValue, forKey: "direction") }
    }
    static var localModel: LocalModel {
        get { LocalModel(rawValue: d.string(forKey: "localModel") ?? "") ?? LocalModelInfo.default }
        set { d.set(newValue.rawValue, forKey: "localModel") }
    }
    static var deviceUID: String? {
        get { d.string(forKey: "deviceUID") }
        set { d.set(newValue, forKey: "deviceUID") }
    }
    static var dictionary: [DictionaryEntry] {
        get {
            guard let data = d.data(forKey: "dictionary"),
                  let list = try? JSONDecoder().decode([DictionaryEntry].self, from: data) else { return [] }
            return list
        }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "dictionary") }
    }
    static var overlayScale: Double {
        get { let v = d.double(forKey: "overlayScale"); return v == 0 ? 1 : v }
        set { d.set(newValue, forKey: "overlayScale") }
    }
}

enum ModelState: Equatable {
    case unknown, missing, installing, installed
    case failed(String)
}

/// Apple 번역 언어 팩 실제 상태 (전략별로 조회).
enum PackState: Equatable, Sendable {
    /// 설치된 전략. macOS 26.4 미만에서는 전략 구분 없이 `.system`.
    enum Variant: Sendable, Equatable { case highFidelity, lowLatency, system }

    case checking
    case installed(Variant)
    case downloadable
    case unsupported

    var isInstalled: Bool { if case .installed = self { true } else { false } }

    var label: String {
        switch self {
        case .checking: "확인 중…"
        case .installed(.highFidelity): "설치됨 (고품질)"
        case .installed(.lowLatency): "설치됨 (저지연)"
        case .installed(.system): "설치됨"
        case .downloadable: "내려받기 필요"
        case .unsupported: "지원되지 않음"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    let gate = NetworkGate()
    let capture = MicrophoneCapture()
    let session: InterpreterSession

    var devices: [AudioInputDevice] = []
    var defaultDevice: AudioInputDevice?
    var hasKey = KeychainItem.geminiKey.exists
    var localModel: LocalModel = Preferences.localModel {
        didSet {
            Preferences.localModel = localModel
            prewarmIfLocal()
        }
    }
    var modelStates: [LocalModel: ModelState] = [:]
    var packEnKo: PackState = .checking
    var packKoEn: PackState = .checking
    var dictionary: [DictionaryEntry] = Preferences.dictionary {
        didSet {
            Preferences.dictionary = dictionary
            session.setDictionary(dictionary)
        }
    }
    var overlayScale: Double = Preferences.overlayScale {
        didSet { Preferences.overlayScale = overlayScale }
    }

    @ObservationIgnored private var deviceMonitor: AudioDeviceMonitor?
    @ObservationIgnored private var installTasks: [LocalModel: Task<Void, Never>] = [:]

    init() {
        let gate = self.gate
        let capture = self.capture
        // 모델·키는 시작할 때마다 다시 읽습니다 (키 값은 메모리에 보관하지 않음).
        let deps = EngineFactory.dependencies(
            audio: capture, gate: gate,
            localModel: { Preferences.localModel },
            key: { KeychainItem.geminiKey.read() }
        )
        session = InterpreterSession(dependencies: deps,
                                     mode: Preferences.mode,
                                     decisionEnabled: false,
                                     direction: Preferences.direction,
                                     deviceUID: Preferences.deviceUID)
        session.setDictionary(dictionary)
        if Preferences.decision && hasKey { session.setDecisionEnabled(true) }
        capture.onEvent = { [weak self] message in self?.session.report(status: message) }
        refreshDevices()
        deviceMonitor = AudioDeviceMonitor { [weak self] in
            Task { @MainActor in self?.refreshDevices() }
        }
        refreshModels()
        Task { await refreshPacks() }
        if CommandLine.arguments.contains("--demo-captions") { loadDemoCaptions() }
        prewarmIfLocal()
    }

    /// 로컬 엔진이 선택되어 있으면 시작 전에 모델을 미리 올립니다 (LocalModels.prewarm).
    /// 새 실행 파일의 첫 로드는 Metal 셰이더 컴파일로 수 초가 걸리므로 시작 버튼 지연을 가립니다.
    /// 실패해도 무시합니다 — 실제 시작 때 같은 오류가 다시 보고됩니다.
    func prewarmIfLocal() {
        guard session.mode == .local, LocalModels.installed(localModel) else { return }
        let model = localModel
        Task.detached(priority: .utility) { try? await LocalModels.prewarm(model) }
    }

    /// QA 용 표본 자막 (`--demo-captions`). 메모리에만 있고 실제 인식 결과가 아닙니다.
    private func loadDemoCaptions() {
        let store = session.store
        let a = UUID(), b = UUID(), c = UUID()
        store.apply(.init(id: a, source: "Good morning. Thanks for coming in today.", language: "en", isFinal: true), engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: a, revision: 1, text: "좋은 아침입니다. 오늘 와 주셔서 감사합니다.")
        store.apply(.init(id: b, source: "어제 쿠버네티스 클러스터를 새로 올렸어요.", language: "ko", isFinal: true), engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: b, revision: 1, text: "I uploaded a new Cubernetis cluster yesterday.")
        let entries = [DictionaryEntry(canonical: "Kubernetes", variants: ["쿠버네티스"])]
        let groups = DictionaryMatcher.groups(in: "어제 쿠버네티스 클러스터를 새로 올렸어요.", entries: entries)
        let applied = DictionaryMatcher.applying(groups.map { ($0, "Kubernetes") }, to: "어제 쿠버네티스 클러스터를 새로 올렸어요.")
        let after = "I uploaded a new Kubernetes cluster yesterday."
        store.applyCorrection(id: b, expectedRevision: 1, source: applied.source, segments: applied.segments,
                              records: applied.corrections.map {
                                  CorrectionRecord(id: $0.id, original: $0.original, replacement: $0.replacement,
                                                   occurrences: $0.occurrences,
                                                   translationBefore: "I uploaded a new Cubernetis cluster yesterday.",
                                                   translationAfter: after)
                              }, translation: after)
        store.apply(.init(id: c, source: "Great, so the migration is", language: "en", isFinal: false), engine: .local, fixedLanguage: nil)
        store.applyTranslation(id: c, revision: 1, text: "좋아요, 그럼 마이그레이션은")
        session.report(status: "데모 자막 (실제 인식 아님)")
    }

    // MARK: - 세션 조작

    var scope: NetworkScope { session.scope }
    var isRunning: Bool { session.isRunning }

    func toggle() { Task { await session.toggle() } }

    func setMode(_ mode: ProcessingMode) {
        Preferences.mode = mode
        Task {
            await session.setMode(mode)
            prewarmIfLocal()
        }
    }

    func setDecision(_ on: Bool) {
        session.setDecisionEnabled(on)
        Preferences.decision = session.decisionEnabled
    }

    func setDirection(_ d: Direction) {
        Preferences.direction = d
        Task { await session.setDirection(d) }
    }

    func selectDevice(_ uid: String?) {
        Preferences.deviceUID = uid
        Task { await session.setDevice(uid) }
    }

    /// 시작 전에 알려야 할 준비 항목.
    var blockers: [Blocker] {
        var out: [Blocker] = []
        let scope = session.scope
        if scope.mode == .local, modelStates[localModel] != .installed {
            out.append(.model(localModel))
        }
        if scope.needsKey, !hasKey { out.append(.key) }
        if packEnKo == .downloadable || packKoEn == .downloadable {
            // 로컬 모드 번역과 교정 후 재번역에 필요.
            if scope.mode == .local || scope.decision { out.append(.packs) }
        }
        if MicrophoneCapture.permission == .denied || MicrophoneCapture.permission == .restricted {
            out.append(.microphone)
        }
        return out
    }

    enum Blocker: Hashable, Identifiable {
        case model(LocalModel), key, packs, microphone
        var id: String {
            switch self {
            case .model(let m): "model-\(m.rawValue)"
            case .key: "key"
            case .packs: "packs"
            case .microphone: "mic"
            }
        }
    }

    // MARK: - 마이크

    var selectedDeviceUID: String? { session.deviceUID }

    /// 현재(또는 시작 시 사용할) 입력 경로.
    var routeDevice: AudioInputDevice? {
        if let active = capture.activeDevice, session.isRunning { return active }
        if let uid = session.deviceUID, let d = devices.first(where: { $0.id == uid }) { return d }
        return defaultDevice
    }

    func refreshDevices() {
        devices = AudioDeviceCatalog.inputDevices()
        defaultDevice = AudioDeviceCatalog.defaultInputDevice()
    }

    func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 키

    func saveKey(_ value: String) throws {
        try KeychainItem.geminiKey.save(value)
        hasKey = KeychainItem.geminiKey.exists
        session.credentialsChanged()
    }

    func deleteKey() throws {
        try KeychainItem.geminiKey.delete()
        hasKey = false
        session.credentialsChanged()
        if session.mode == .live, session.isRunning {
            Task { await session.stop() }
        }
        Preferences.decision = session.decisionEnabled
    }

    // MARK: - 로컬 모델

    func refreshModels() {
        for m in LocalModel.allCases where modelStates[m] != .installing {
            modelStates[m] = LocalModels.installed(m) ? .installed : .missing
        }
    }

    func install(_ model: LocalModel) {
        guard installTasks[model] == nil else { return }
        modelStates[model] = .installing
        installTasks[model] = Task { [weak self] in
            do {
                try await LocalModels.install(model)
                self?.modelStates[model] = LocalModels.installed(model) ? .installed : .failed("설치를 확인하지 못했습니다")
                if model == self?.localModel { self?.prewarmIfLocal() }
            } catch {
                self?.modelStates[model] = .failed(error.localizedDescription)
            }
            self?.installTasks[model] = nil
        }
    }

    static var modelsDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Maru/Models", directoryHint: .isDirectory)
    }

    func revealModels() {
        let url = Self.modelsDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - 언어 팩 (Apple 번역)

    /// 고품질(highFidelity) 우선, 없으면 저지연(lowLatency) 설치 여부를 확인합니다.
    /// 기본 LanguageAvailability() 는 배포 대상에 따라 설치되지 않은 전략을 보고할 수 있어 전략을 명시합니다.
    func refreshPacks() async {
        let en = Locale.Language(identifier: "en")
        let ko = Locale.Language(identifier: "ko")
        packEnKo = await Self.state(from: en, to: ko)
        packKoEn = await Self.state(from: ko, to: en)
    }

    private nonisolated static func state(from: Locale.Language, to: Locale.Language) async -> PackState {
        guard #available(macOS 26.4, *) else {
            return map(await LanguageAvailability().status(from: from, to: to), variant: .system) ?? .unsupported
        }
        var supported = false
        for (strategy, variant) in [(TranslationSession.Strategy.highFidelity, PackState.Variant.highFidelity),
                                    (.lowLatency, .lowLatency)] {
            switch await LanguageAvailability(preferredStrategy: strategy).status(from: from, to: to) {
            case .installed: return .installed(variant)
            case .supported: supported = true
            case .unsupported: break
            @unknown default: break
            }
        }
        return supported ? .downloadable : .unsupported
    }

    private nonisolated static func map(_ s: LanguageAvailability.Status, variant: PackState.Variant) -> PackState? {
        switch s {
        case .installed: .installed(variant)
        case .supported: .downloadable
        case .unsupported: .unsupported
        @unknown default: nil
        }
    }

    var packsReady: Bool { packEnKo.isInstalled && packKoEn.isInstalled }
}
