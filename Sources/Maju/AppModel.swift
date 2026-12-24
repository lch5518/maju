import AppKit
import Foundation
import LocalKit
import MajuCapture
import MajuCore
import MajuEngines
import Observation
import Translation

/// 설정 저장소. 실제 앱은 UserDefaults.standard, 화면 검수 데모(`--ui-demo`)는 메모리 전용입니다.
/// 메모리 전용 저장소는 디스크의 어떤 설정도 읽거나 쓰지 않습니다.
@MainActor
final class PreferenceStore {
    private let defaults: UserDefaults?
    private var memory: [String: Any]

    static let standard = PreferenceStore(defaults: .standard)

    static func volatile(_ seed: [String: Any] = [:]) -> PreferenceStore {
        PreferenceStore(defaults: nil, memory: seed)
    }

    /// 이름을 붙인 별도 사용자 기본값 도메인 (실제 앱 도메인과 섞이지 않음). 열 수 없으면 메모리 전용.
    static func suite(_ name: String) -> PreferenceStore {
        guard let defaults = UserDefaults(suiteName: name) else { return .volatile() }
        return PreferenceStore(defaults: defaults)
    }

    private init(defaults: UserDefaults?, memory: [String: Any] = [:]) {
        self.defaults = defaults
        self.memory = memory
    }

    var isVolatile: Bool { defaults == nil }

    func string(forKey key: String) -> String? { defaults?.string(forKey: key) ?? memory[key] as? String }
    func bool(forKey key: String) -> Bool { defaults?.bool(forKey: key) ?? (memory[key] as? Bool ?? false) }
    func double(forKey key: String) -> Double { defaults?.double(forKey: key) ?? (memory[key] as? Double ?? 0) }
    func data(forKey key: String) -> Data? { defaults?.data(forKey: key) ?? memory[key] as? Data }

    func set(_ value: Any?, forKey key: String) {
        if let defaults {
            defaults.set(value, forKey: key)
        } else {
            memory[key] = value
        }
    }
}

/// 저장되는 설정 (대화 내용은 저장하지 않음). 키 이름은 바꾸지 않습니다.
@MainActor
enum Preferences {
    static var store: PreferenceStore = {
        guard let demo = LaunchOptions.current.demo else { return .standard }
        return .volatile(seed(for: demo))
    }()
    private static var d: PreferenceStore { store }

    /// 데모 시작 값 (메모리에만 있음).
    static func seed(for demo: DemoOptions) -> [String: Any] {
        var seed: [String: Any] = [
            "mode": demo.scope.mode.rawValue,
            "decision": demo.scope.decision,
            "direction": demo.direction.rawValue,
            "dictionary": (try? JSONEncoder().encode(DemoScript.dictionary)) ?? Data(),
        ]
        if let s = demo.captionScale { seed["captionScale"] = s }
        if let s = demo.overlayScale { seed["overlayScale"] = s }
        if let t = demo.overlayTransparency { seed["overlayTransparency"] = t }
        seed["appLanguage"] = (demo.language ?? .ko).rawValue
        seed["languageFirst"] = demo.languagePair.first
        seed["languageSecond"] = demo.languagePair.second
        return seed
    }

    static var appLanguage: AppLanguageSetting {
        get { AppLanguageSetting(rawValue: d.string(forKey: "appLanguage") ?? "") ?? .system }
        set { d.set(newValue.rawValue, forKey: "appLanguage") }
    }

    static var languagePair: LanguagePair {
        get {
            let first = d.string(forKey: "languageFirst") ?? Lang.english
            let second = d.string(forKey: "languageSecond") ?? Lang.korean
            return LanguagePair(first: first, second: second)
        }
        set {
            d.set(newValue.first, forKey: "languageFirst")
            d.set(newValue.second, forKey: "languageSecond")
        }
    }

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
    /// 자체 점검용 (메인 액터 밖에서 읽기만): 저장된 모델 선택.
    nonisolated static var storedLocalModel: LocalModel {
        LocalModel(rawValue: UserDefaults.standard.string(forKey: "localModel") ?? "") ?? LocalModelInfo.default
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
    /// 항상 위 자막 창 글자 배율.
    static var overlayScale: Double {
        get { let v = d.double(forKey: "overlayScale"); return v == 0 ? 1 : v }
        set { d.set(newValue, forKey: "overlayScale") }
    }
    /// 자막 창 배경 투명도 (0.3–0.95). 저장값이 없으면 기본값(80%), 범위 밖이면 범위 안으로 맞춥니다.
    /// 직접 고른 값은 기본값이 바뀌어도 그대로입니다 (예전 기본 70%를 고른 경우 포함).
    static var overlayTransparency: Double {
        get { OverlayBackground.stored(d.double(forKey: "overlayTransparency")) }
        set { d.set(newValue, forKey: "overlayTransparency") }
    }
    /// 항상 위 자막 창 위치·크기 (`OverlayFrame`, 창 테두리만). 실제 앱은 설정 저장소, 데모는 메모리입니다.
    /// `--demo-remember-frame` 데모만 검사용 별도 도메인에 두어 다시 실행해도 남습니다 (다른 설정은 여전히 메모리).
    static var overlayFrame: CGRect? {
        get { OverlayFrame.decode(frameStore.string(forKey: "overlayFrame")) }
        set { frameStore.set(newValue.map(OverlayFrame.encode), forKey: "overlayFrame") }
    }
    private static let frameTestStore: PreferenceStore? =
        LaunchOptions.current.demo?.rememberFrame == true ? .suite(OverlayFrame.testStoreName) : nil
    private static var frameStore: PreferenceStore { frameTestStore ?? store }
    /// 메인 창 자막 글자 배율.
    static var captionScale: Double {
        get { let v = d.double(forKey: "captionScale"); return v == 0 ? 1 : v }
        set { d.set(newValue, forKey: "captionScale") }
    }
    /// 시작 시 자동으로 GitHub Releases 새 버전을 확인할지 (기본 켬).
    static var autoCheckUpdates: Bool {
        get { !d.bool(forKey: "autoCheckUpdatesOff") }
        set { d.set(newValue ? nil : true, forKey: "autoCheckUpdatesOff") }
    }
    /// 마지막으로 업데이트를 확인한 시각.
    static var lastUpdateCheck: Date? {
        get {
            let t = d.double(forKey: "lastUpdateCheck")
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            d.set(newValue?.timeIntervalSince1970, forKey: "lastUpdateCheck")
        }
    }
    /// 사용자가 메인 창 배너에서 '나중에'로 닫은 버전.
    static var dismissedUpdateVersion: String? {
        get { d.string(forKey: "dismissedUpdateVersion") }
        set { d.set(newValue, forKey: "dismissedUpdateVersion") }
    }
}

enum ModelState: Equatable {
    case unknown, missing, installed
    /// 내려받는 중 (진행률은 첫 보고 전까지 nil).
    case installing(InstallProgress?)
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

    var label: String { label(in: AppLanguage.active) }

    func label(in lang: AppLanguage) -> String {
        switch self {
        case .checking: lang.t("확인 중…", "Checking…")
        case .installed(.highFidelity): lang.t("설치됨 (고품질)", "Installed (High Fidelity)")
        case .installed(.lowLatency): lang.t("설치됨 (저지연)", "Installed (Low Latency)")
        case .installed(.system): lang.t("설치됨", "Installed")
        case .downloadable: lang.t("내려받기 필요", "Download Required")
        case .unsupported: lang.t("지원되지 않음", "Unsupported")
        }
    }
}

@MainActor
@Observable
final class AppModel {
    /// 글자 배율 범위 (메인 창·자막 창 공통).
    static let scaleRange: ClosedRange<Double> = 0.7...2.0
    static let scaleStep = 0.1

    let options: LaunchOptions
    let gate = NetworkGate()
    /// 실제 마이크. 데모에서는 만들지 않습니다.
    let capture: MicrophoneCapture?
    let session: InterpreterSession
    /// 다른 앱을 쓰는 중에도 시작/정지하는 전역 단축키(기본 ⌃⇧↩). 등록은 AppDelegate 가 앱 시작 때 한 번 합니다.
    let shortcut: GlobalShortcut
    /// 다른 앱을 쓰는 중에도 항상 위 자막 창을 열고 닫는 전역 단축키(기본 ⌃⇧K). 등록은 AppDelegate 가 앱 시작 때 한 번 합니다.
    let captionsShortcut: GlobalShortcut
    /// GitHub Releases 원클릭 앱 자동 업데이터. 자동 확인은 AppDelegate 시작 시 한 번만 트리거합니다.
    let updater: AppUpdater

    var devices: [AudioInputDevice] = []
    var defaultDevice: AudioInputDevice?
    var hasKey: Bool
    /// 사용자가 설정한 표시 언어 (시스템 설정 따름 / 한국어 / English).
    var appLanguageSetting: AppLanguageSetting {
        didSet {
            guard appLanguageSetting != oldValue else { return }
            Preferences.appLanguage = appLanguageSetting
            applyResolvedLanguage()
        }
    }
    /// 현재 화면에 적용 중인 표시 언어. 바뀌면 모든 SwiftUI 창이 즉시 다시 그려집니다.
    private(set) var language: AppLanguage
    var localModel: LocalModel = Preferences.localModel {
        didSet {
            guard localModel != oldValue else { return }
            Preferences.localModel = localModel
            ensureLanguagePairSupported()
            if session.mode == .local, session.isRunning {
                Task { await session.reloadLocalEngine() }
            } else {
                prewarmIfLocal()
            }
        }
    }
    var modelStates: [LocalModel: ModelState] = [:]
    /// 끝나지 않은 이전 내려받기에서 이어 쓸 수 있는 바이트 (다시 받을 때 처음부터 받지 않음).
    var resumableBytes: [LocalModel: Int64] = [:]
    /// 현재 선택된 언어 쌍(`first → second`, `second → first`)의 Apple 번역 언어 팩 상태.
    var packForward: PackState = .checking
    var packReverse: PackState = .checking
    var dictionary: [DictionaryEntry] = Preferences.dictionary {
        didSet {
            Preferences.dictionary = dictionary
            session.setDictionary(dictionary)
        }
    }
    var overlayScale: Double = Preferences.overlayScale {
        didSet { Preferences.overlayScale = overlayScale }
    }
    var captionScale: Double = Preferences.captionScale {
        didSet { Preferences.captionScale = captionScale }
    }
    /// 자막 창 배경 투명도 (설정 › 일반). 열려 있는 자막 창에 바로 적용되고 저장됩니다.
    var overlayTransparency: Double = Preferences.overlayTransparency {
        didSet { Preferences.overlayTransparency = overlayTransparency }
    }
    /// 항상 위 자막 창이 열려 있는지 (창이 직접 알려 줌).
    var overlayOpen = false {
        didSet { if overlayOpen != oldValue { shortcut.log?("자막 창 \(overlayOpen ? "열림" : "닫힘") · " + Self.focusDescription()) } }
    }
    /// 단축키(전역 단축키, 마주 안 ⌘↩·"통역" 메뉴)로 통역을 시작할 때 자막 창을 보이게 할지 (설정 › 단축키, 기본 켬).
    /// 전역 단축키 켜기/끄기와 따로 저장합니다 (끈 경우에만 `Self.captionsOffKey` 에 씀).
    var showsCaptionsOnShortcutStart: Bool {
        didSet {
            shortcutStore.set(showsCaptionsOnShortcutStart ? nil : true, forKey: Self.captionsOffKey)
            shortcut.log?("단축키로 시작할 때 자막 창: \(showsCaptionsOnShortcutStart ? "켬" : "끔")")
        }
    }
    static let captionsOffKey = "shortcutStartCaptionsOff"
    /// 자막 창을 보이게 하는 동작. 앱 장면(MajuCommands)이 연결하며 마주를 활성화하지 않습니다 (테스트는 가짜).
    @ObservationIgnored var revealCaptions: (() -> CaptionReveal)?
    /// 메인 창을 열거나 앞으로 가져오는 동작. 앱 장면(MajuCommands)이 연결합니다 (Dock 클릭·초기 복원 보호).
    @ObservationIgnored var revealMain: (() -> Void)?
    /// 메뉴 막대 팝업에서 메인 창 열기 (다른 앱이 앞일 때도 번들 활성화 포함).
    @ObservationIgnored var openMainFromMenuBar: (() -> Void)?
    /// 자막 창 열기/닫기 토글. 메뉴 막대 팝업(`NSPopover`)에서 SwiftUI 씬 액션을 부르기 위해 연결합니다.
    @ObservationIgnored var toggleCaptionsWindow: (() -> Void)?
    /// 설정 창 열기. 메뉴 막대 팝업(`NSPopover`)에서 SwiftUI 씬 액션을 부르기 위해 연결합니다.
    @ObservationIgnored var openSettingsWindow: (() -> Void)?
    /// 설정 창에서 보이는 탭 (메뉴 막대 창의 "바꾸기…"가 단축키 탭을 바로 열 수 있도록 모델에 둠).
    var settingsTab: SettingsTab
    /// 실행 인자로 넣은 표본 자막. 남아 있는 동안 "실제 인식 아님" 띠를 보여 줍니다.
    private(set) var sampleCaptionIDs: Set<UUID> = []

    @ObservationIgnored private var deviceMonitor: AudioDeviceMonitor?
    @ObservationIgnored private var installTasks: [LocalModel: Task<Void, Never>] = [:]
    /// 전역 단축키로 시작한 시작/정지 작업 (끝나기 전의 누름은 무시).
    @ObservationIgnored private var shortcutTask: Task<Void, Never>?
    /// 단축키 설정 저장소 (실제 앱은 Preferences.store, `--demo-hotkey-test` 는 별도 검사 저장소).
    @ObservationIgnored private let shortcutStore: PreferenceStore

    init(options: LaunchOptions = .current) {
        self.options = options
        let initialSetting: AppLanguageSetting = if let demo = options.demo {
            Preferences.store.string(forKey: "appLanguage").flatMap(AppLanguageSetting.init(rawValue:))
                ?? demo.language ?? .ko
        } else {
            Preferences.appLanguage
        }
        let initialLanguage = initialSetting.resolved()
        self.appLanguageSetting = initialSetting
        self.language = initialLanguage
        AppLanguage.active = initialLanguage
        settingsTab = options.demo?.settingsTab ?? .general
        let gate = self.gate
        let initialMode = Preferences.mode
        let initialSupported = initialMode == .local ? Preferences.localModel.supportedLanguages : Lang.allSupported
        let initialPair = Preferences.languagePair.clamped(to: initialSupported)
        let deps: InterpreterSession.Dependencies
        if let demo = options.demo {
            // 격리 데모: 마이크·네트워크·Keychain·모델을 쓰지 않는 합성 부품만 연결합니다.
            capture = nil
            // 데모의 키 상태는 실행 인자로 정해지고 바뀌지 않습니다 (저장·삭제는 거부).
            let demoKey = demo.hasKey && !demo.missing.contains(.key)
            hasKey = demoKey
            deps = DemoEngines.dependencies(audio: DemoAudioInput(), gate: gate, hasKey: { demoKey })
            session = InterpreterSession(dependencies: deps, mode: initialMode, decisionEnabled: false,
                                         direction: Preferences.direction, languagePair: initialPair, deviceUID: nil)
        } else {
            let capture = MicrophoneCapture()
            self.capture = capture
            hasKey = KeychainItem.geminiKey.exists
            // 모델·키는 시작할 때마다 다시 읽습니다 (키 값은 메모리에 보관하지 않음).
            deps = EngineFactory.dependencies(
                audio: capture, gate: gate,
                localModel: { Preferences.localModel },
                key: { KeychainItem.geminiKey.read() }
            )
            session = InterpreterSession(dependencies: deps,
                                         mode: initialMode,
                                         decisionEnabled: false,
                                         direction: Preferences.direction,
                                         languagePair: initialPair,
                                         deviceUID: Preferences.deviceUID)
        }
        // 격리 데모는 전역 단축키를 등록하지 않습니다. `--demo-hotkey-test` 만 검사 전용 키(F16–F19)를
        // 별도 저장소(app.maju.Maju.uidemo.hotkey)와 함께 씁니다 (실제 기본 ⌃⇧↩ 와 겹치지 않음).
        shortcutStore = options.demo?.hotKeyTest == true ? .suite(GlobalShortcut.testStoreName) : Preferences.store
        if let demo = options.demo {
            shortcut = demo.hotKeyTest
                ? GlobalShortcut(registrar: CarbonHotKeyRegistrar.shared.channel(),
                                 configuration: demo.hotKeyRealDefault ? .hotKeyTestRealDefault : .hotKeyTest,
                                 store: shortcutStore)
                : GlobalShortcut(registrar: nil)
            captionsShortcut = GlobalShortcut(registrar: nil, configuration: .captions, store: shortcutStore)
        } else {
            shortcut = GlobalShortcut(registrar: CarbonHotKeyRegistrar.shared.channel(), store: shortcutStore)
            captionsShortcut = GlobalShortcut(registrar: CarbonHotKeyRegistrar.shared.channel(),
                                              configuration: .captions,
                                              store: shortcutStore)
        }
        updater = AppUpdater(options: options)
        showsCaptionsOnShortcutStart = !shortcutStore.bool(forKey: Self.captionsOffKey)
        session.setDictionary(dictionary)
        if Preferences.decision && hasKey { session.setDecisionEnabled(true) }
        capture?.onEvent = { [weak self] message in self?.session.report(status: message) }
        refreshDevices()
        if !isDemo {
            deviceMonitor = AudioDeviceMonitor { [weak self] in
                Task { @MainActor in self?.refreshDevices() }
            }
        }
        refreshModels()
        Task { await refreshPacks() }
        // 합성 통역을 바로 시작하는 데모는 빈 화면에서 시작합니다 (같은 대본의 표본과 겹쳐 보이지 않도록).
        if options.sampleCaptions || (options.demo?.samples == true && options.demo?.autoStart != true) {
            sampleCaptionIDs = if options.demo?.lateTurns == true {
                SampleCaptions.loadLateTurns(into: session.store)
            } else if options.demo?.rapidTurns == true {
                SampleCaptions.loadRapidTurns(into: session.store)
            } else if options.demo?.correctionLast == true {
                SampleCaptions.loadCorrectionLast(into: session.store)
            } else {
                SampleCaptions.load(into: session.store)
            }
        }
        demoError = options.demo?.error
        shortcut.onPress = { [weak self] in
            guard let self, !self.captionsShortcut.isRecording else { return }
            self.toggleFromShortcut()
        }
        captionsShortcut.onPress = { [weak self] in
            guard let self, !self.shortcut.isRecording else { return }
            self.toggleCaptionsFromShortcut()
        }
        shortcut.conflictName = { [weak self] candidate in
            guard let self, self.captionsShortcut.enabled, self.captionsShortcut.combo == candidate else { return nil }
            return L("자막 창 보기/닫기 \(candidate.symbols)", "Show/Close Caption Window \(candidate.symbols)", lang: self.language)
        }
        captionsShortcut.conflictName = { [weak self] candidate in
            guard let self, self.shortcut.enabled, self.shortcut.combo == candidate else { return nil }
            return L("통역 시작/정지 \(candidate.symbols)", "Start/Stop Interpreting \(candidate.symbols)", lang: self.language)
        }
        updater.onBeforeRelaunch = { [weak self] in await self?.session.stop() }
        if options.demo?.hotKeyTest == true { startHotKeyTestLog() }
        prewarmIfLocal()
    }

    var isDemo: Bool { options.isDemo }

    /// 시스템 설정 따름일 때 macOS 언어 변경을 다시 반영합니다.
    func refreshLanguage() {
        applyResolvedLanguage()
    }

    private func applyResolvedLanguage() {
        let resolved = appLanguageSetting.resolved()
        if language != resolved { language = resolved }
        AppLanguage.active = resolved
    }

    /// 오류 배너 문구. 데모의 `--demo-error` 는 배너 배치 검수용입니다.
    var errorMessage: String? { session.errorMessage ?? demoError }
    private var demoError: String?

    func dismissError() {
        session.dismissError()
        demoError = nil
    }

    /// 표본 자막이 아직 화면에 남아 있는지.
    var showsSampleNotice: Bool {
        !sampleCaptionIDs.isEmpty && session.store.captions.contains { sampleCaptionIDs.contains($0.id) }
    }

    /// 로컬 엔진이 선택되어 있으면 시작 전에 모델을 미리 올립니다 (LocalModels.prewarm).
    /// 새 실행 파일의 첫 로드는 Metal 셰이더 컴파일로 수 초가 걸리므로 시작 버튼 지연을 가립니다.
    /// 실패해도 무시합니다 — 실제 시작 때 같은 오류가 다시 보고됩니다.
    func prewarmIfLocal() {
        // 통역 중에는 미리 올리지 않습니다: 실행 중 모델을 바꿀 때는 reloadLocalEngine 이 이전 모델을 먼저 정리한 뒤 새 모델을 올립니다.
        guard !isDemo, session.mode == .local, !session.isRunning, LocalModels.installed(localModel) else { return }
        let model = localModel
        Task.detached(priority: .utility) { try? await LocalModels.prewarm(model) }
    }

    // MARK: - 세션 조작

    var scope: NetworkScope { session.scope }
    var isRunning: Bool { session.isRunning }

    func toggle() { Task { await session.toggle() } }

    enum ShortcutAction: Equatable {
        case start, stop
        /// 시작 중·정지 중에는 누름을 무시합니다 (큐에 쌓아 뒤집히지 않도록).
        case ignoredTransition
        /// 앞 누름의 시작/정지가 아직 끝나지 않음.
        case ignoredPending
    }

    /// 전역 단축키를 새로 누를 때: 대기 → 시작, 통역 중 → 정지. 전환 중이거나 앞 누름이 끝나지 않았으면 무시합니다.
    /// 앱을 활성화하거나 창을 열지 않습니다.
    @discardableResult
    func toggleFromShortcut() -> ShortcutAction {
        let action = Self.shortcutAction(phase: session.phase, busy: shortcutTask != nil)
        switch action {
        case .ignoredPending:
            shortcut.log?("누름: 앞 시작/정지가 끝나지 않아 무시")
            return action
        case .ignoredTransition:
            shortcut.log?("누름: 전환 중(\(session.phase))이라 무시")
            return action
        case .start, .stop:
            break
        }
        shortcut.log?("누름 → \(action == .start ? "시작" : "정지") · " + Self.focusDescription())
        shortcutTask = Task { [weak self] in
            guard let self else { return }
            if action == .start { await startRevealingCaptions() } else { await session.stop() }
            shortcutTask = nil
        }
        return action
    }

    /// 전역 단축키로 자막 창을 열거나 닫습니다. 다른 앱(노션 등)이 앞이어도 포커스를 빼앗지 않습니다.
    func toggleCaptionsFromShortcut() {
        toggleCaptionsWindow?()
    }

    /// ⌘↩ · "통역" 메뉴의 통역 시작/정지 (통역 중·시작 중이면 정지, 대기이면 시작: 이전 ⌘↩ 그대로).
    /// 이 명령으로 시작하면 설정에 따라 자막 창을 보이게 합니다. 누른 채 자동 반복은 무시합니다 (한 번 누르면 한 번).
    func toggleFromCommand(isRepeat: Bool = false) {
        guard !isRepeat else { shortcut.log?("⌘↩ 누른 채 반복: 무시"); return }
        shortcut.log?("⌘↩ → \(isRunning ? "정지" : "시작")")
        if isRunning { toggle() } else { Task { await startRevealingCaptions() } }
    }

    /// 단축키로 시작: 이 호출이 통역을 시작했고 설정이 켜져 있으면 자막 창을 보이게 합니다.
    /// 시작하지 못했거나(오류·이미 시작함) 정지·무시한 누름이면 열지 않습니다. 통역 중 설정을 바꿔도 열지 않습니다.
    private func startRevealingCaptions() async {
        guard await session.start(), showsCaptionsOnShortcutStart else { return }
        let result = revealCaptions?()
        shortcut.log?("자막 창 보이기: \(result?.rawValue ?? "연결 없음") · " + Self.focusDescription())
        if shortcut.log != nil { // 검사 기록: 자막 창이 열린 뒤의 키 창 (마주 안 ⌘↩ 는 앞의 키 창 유지)
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                self?.shortcut.log?("키 창: \(NSApp.keyWindow?.title ?? "없음")")
            }
        }
    }

    /// 전역 단축키 누름의 동작: 안정된 상태(대기·통역 중)에서만 시작/정지합니다.
    static func shortcutAction(phase: InterpreterSession.Phase, busy: Bool) -> ShortcutAction {
        if busy { return .ignoredPending }
        switch phase {
        case .idle: return .start
        case .running: return .stop
        case .starting, .stopping: return .ignoredTransition
        }
    }

    /// 단축키 처리 중인지 (테스트용).
    var shortcutBusy: Bool { shortcutTask != nil }

    /// 검사 기록용: 이 앱이 활성인지와 맨 앞 앱.
    private static func focusDescription() -> String {
        let front = NSWorkspace.shared.frontmostApplication
        return "마주 활성=\(NSApp?.isActive ?? false) · 맨 앞=\(front?.localizedName ?? "?")(\(front?.processIdentifier ?? -1))"
    }

    /// `--demo-hotkey-test`: 단축키 기록과 세션 단계 변화를 표준 출력으로 남깁니다 (scripts/hotkey-check.sh 가 읽음).
    private func startHotKeyTestLog() {
        let start = ContinuousClock.now
        let stamp = { () -> String in
            let t = (ContinuousClock.now - start).components
            return String(format: "%7.3f", Double(t.seconds) + Double(t.attoseconds) / 1e18)
        }
        shortcut.log = { line in
            print("[hotkey \(stamp())] \(line)")
            fflush(stdout)
        }
        shortcut.log?("단축키로 시작할 때 자막 창: \(showsCaptionsOnShortcutStart ? "켬" : "끔")")
        Task { @MainActor [weak self] in
            var last: InterpreterSession.Phase?
            while !Task.isCancelled {
                guard let self else { return }
                let phase = self.session.phase
                if phase != last {
                    self.shortcut.log?("세션 \(phase)")
                    last = phase
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    func setMode(_ mode: ProcessingMode) {
        Preferences.mode = mode
        Task {
            await session.setMode(mode)
            ensureLanguagePairSupported()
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

    /// 현재 선택된 통역 언어 쌍.
    var languagePair: LanguagePair { session.languagePair }

    /// 현재 활성 처리 엔진·로컬 모델이 온디바이스 번역까지 지원하는 언어 목록.
    /// Whisper·Gemini Live: 25개 언어, Cohere Transcribe 2.0: 13개 언어.
    var supportedLanguages: [String] {
        session.mode == .local ? localModel.supportedLanguages : Lang.allSupported
    }

    func setLanguagePair(_ newPair: LanguagePair) {
        let clamped = newPair.clamped(to: supportedLanguages)
        guard clamped != session.languagePair else { return }
        Preferences.languagePair = clamped
        packForward = .checking
        packReverse = .checking
        Task {
            await session.setLanguagePair(clamped)
            await refreshPacks()
        }
    }

    func setFirstLanguage(_ code: String) {
        if code == languagePair.second {
            swapLanguages()
        } else {
            setLanguagePair(LanguagePair(first: code, second: languagePair.second))
        }
    }

    func setSecondLanguage(_ code: String) {
        if code == languagePair.first {
            swapLanguages()
        } else {
            setLanguagePair(LanguagePair(first: languagePair.first, second: code))
        }
    }

    func swapLanguages() {
        setLanguagePair(languagePair.swapped)
    }

    /// 모델이나 처리 엔진을 바꿨을 때 현재 언어 쌍이 지원 범위 밖이면 지원하는 언어로 안전하게 맞춥니다.
    private func ensureLanguagePairSupported() {
        let clamped = session.languagePair.clamped(to: supportedLanguages)
        guard clamped != session.languagePair else { return }
        Preferences.languagePair = clamped
        packForward = .checking
        packReverse = .checking
        Task {
            await session.setLanguagePair(clamped)
            await refreshPacks()
        }
    }

    func selectDevice(_ uid: String?) {
        Preferences.deviceUID = uid
        Task { await session.setDevice(uid) }
    }

    /// 모든 자막 지우기 (⇧⌘⌫).
    func clearCaptions() {
        session.clearCaptions()
        sampleCaptionIDs = []
    }

    /// 표본 자막만 지웁니다. 그 사이 실제 통역으로 들어온 자막은 그대로 둡니다.
    func clearSampleCaptions() {
        session.store.remove(ids: sampleCaptionIDs)
        sampleCaptionIDs = []
    }

    // MARK: - 글자 크기

    func adjustCaptionScale(by steps: Int) {
        captionScale = Self.clampScale(captionScale + Double(steps) * Self.scaleStep)
    }

    func adjustOverlayScale(by steps: Int) {
        overlayScale = Self.clampScale(overlayScale + Double(steps) * Self.scaleStep)
    }

    static func clampScale(_ value: Double) -> Double {
        let rounded = (value * 10).rounded() / 10
        return min(scaleRange.upperBound, max(scaleRange.lowerBound, rounded))
    }

    /// 시작 전에 알려야 할 준비 항목.
    var blockers: [Blocker] {
        var out: [Blocker] = []
        let scope = session.scope
        if scope.mode == .local, modelStates[localModel] != .installed {
            out.append(.model(localModel))
        }
        if scope.needsKey, !hasKey { out.append(.key) }
        let needsPack: Bool = switch session.direction {
        case .auto: packForward == .downloadable || packReverse == .downloadable
        case .enToKo: packForward == .downloadable
        case .koToEn: packReverse == .downloadable
        }
        if needsPack {
            // 로컬 모드 번역과 교정 후 재번역에 필요.
            if scope.mode == .local || scope.decision { out.append(.packs) }
        }
        if microphoneDenied { out.append(.microphone) }
        return out
    }

    private var microphoneDenied: Bool {
        if let demo = options.demo { return demo.missing.contains(.mic) }
        return MicrophoneCapture.permission == .denied || MicrophoneCapture.permission == .restricted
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
        if let active = capture?.activeDevice, session.isRunning { return active }
        if let uid = session.deviceUID, let d = devices.first(where: { $0.id == uid }) { return d }
        return defaultDevice
    }

    /// 마이크 표시 이름 (데모는 합성 입력이라고 밝힘).
    var microphoneName: String {
        if isDemo { return L("데모 입력 (마이크 사용 안 함)", "Demo Input (No Microphone)", lang: language) }
        if let uid = session.deviceUID, !devices.contains(where: { $0.id == uid }) {
            return L("연결 안 됨 (저장된 장치)", "Disconnected (Saved Device)", lang: language)
        }
        return routeDevice?.name ?? L("마이크 없음", "No Microphone", lang: language)
    }

    var microphoneRoute: String? {
        if isDemo { return L("합성 레벨 · 오디오 없음", "Synthetic level · No audio", lang: language) }
        return routeDevice.map { "\($0.routeDescription(in: language)) → \(L("16 kHz 모노", "16 kHz mono", lang: language))" }
    }

    var microphoneSymbol: String {
        if isDemo { return "waveform" }
        return routeDevice?.transport.symbol ?? "mic.slash"
    }

    func refreshDevices() {
        guard !isDemo else { return }
        devices = AudioDeviceCatalog.inputDevices()
        defaultDevice = AudioDeviceCatalog.defaultInputDevice()
    }

    func openMicrophoneSettings() {
        guard !isDemo else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 키

    func saveKey(_ value: String) throws {
        guard !isDemo else { throw DemoRestriction() }
        try KeychainItem.geminiKey.save(value)
        hasKey = KeychainItem.geminiKey.exists
        session.credentialsChanged()
    }

    func deleteKey() throws {
        guard !isDemo else { throw DemoRestriction() }
        try KeychainItem.geminiKey.delete()
        hasKey = false
        session.credentialsChanged()
        if session.mode == .live, session.isRunning {
            Task { await session.stop() }
        }
        Preferences.decision = session.decisionEnabled
    }

    struct DemoRestriction: LocalizedError {
        var errorDescription: String? {
            L("데모 모드에서는 Keychain을 읽거나 쓰지 않습니다.", "Demo mode does not read or write the Keychain.")
        }
    }

    // MARK: - 로컬 모델

    func refreshModels() {
        if let demo = options.demo {
            for m in LocalModel.allCases {
                modelStates[m] = demo.missing.contains(.model) ? .missing : .installed
            }
            return
        }
        for m in LocalModel.allCases where installTasks[m] == nil {
            let installed = LocalModels.installed(m)
            if !installed, case .failed = modelStates[m] {
                // 실패 표시는 다시 시도할 때까지 둡니다.
            } else {
                modelStates[m] = installed ? .installed : .missing
            }
            resumableBytes[m] = installed ? 0 : LocalModels.resumableBytes(m)
        }
    }

    /// 모델 설치: 고정된 파일을 HTTPS 로 받으며 SHA-256 을 확인하고, 모두 확인되면 한 번에 제자리로 옮깁니다.
    /// 이미 설치된 모델은 네트워크를 쓰지 않습니다. 다른 모델이나 선택한 모델 설정은 바꾸지 않습니다.
    func install(_ model: LocalModel) {
        guard !isDemo, installTasks[model] == nil else { return }
        modelStates[model] = .installing(nil)
        installTasks[model] = Task { [weak self] in
            do {
                try await LocalModels.install(model) { p in
                    // 진행 보고는 백그라운드에서 초당 4번 정도: 순서를 지켜 메인 스레드로 넘깁니다.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self, self.installTasks[model] != nil else { return }
                            self.modelStates[model] = .installing(p)
                        }
                    }
                }
                let lang = self?.language ?? AppLanguage.active
                self?.modelStates[model] = LocalModels.installed(model)
                    ? .installed
                    : .failed(L("설치를 확인하지 못했습니다", "Could not verify installation", lang: lang))
                if model == self?.localModel { self?.prewarmIfLocal() }
            } catch is CancellationError {
                self?.modelStates[model] = .missing
            } catch {
                let lang = self?.language ?? AppLanguage.active
                self?.modelStates[model] = .failed(EngineErrorText.describe(error, lang: lang))
            }
            self?.installTasks[model] = nil
            self?.resumableBytes[model] = LocalModels.installed(model) ? 0 : LocalModels.resumableBytes(model)
        }
    }

    /// 내려받기 취소. 받은 파일·부분은 남겨 두어 다시 받을 때 이어서 받습니다.
    func cancelInstall(_ model: LocalModel) {
        installTasks[model]?.cancel()
    }

    static var modelsDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Maju/Models", directoryHint: .isDirectory)
    }

    func revealModels() {
        guard !isDemo else { return }
        let url = Self.modelsDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - 언어 팩 (Apple 번역)

    /// 고품질(highFidelity) 우선, 없으면 저지연(lowLatency) 설치 여부를 현재 언어 쌍 기준으로 확인합니다.
    /// 기본 LanguageAvailability() 는 배포 대상에 따라 설치되지 않은 전략을 보고할 수 있어 전략을 명시합니다.
    func refreshPacks() async {
        let pair = session.languagePair
        if let demo = options.demo {
            let state: PackState = demo.missing.contains(.packs) ? .downloadable : .installed(.highFidelity)
            packForward = state
            packReverse = state
            return
        }
        let first = Locale.Language(identifier: pair.first)
        let second = Locale.Language(identifier: pair.second)
        let fwd = await Self.state(from: first, to: second)
        let rev = await Self.state(from: second, to: first)
        guard session.languagePair == pair else { return }
        packForward = fwd
        packReverse = rev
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

    var packsReady: Bool { packForward.isInstalled && packReverse.isInstalled }
}
