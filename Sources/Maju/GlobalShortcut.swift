import Carbon.HIToolbox
import Foundation
import MajuCore
import Observation

// 다른 앱을 쓰는 중에도 연속 통역을 시작/정지하는 전역 단축키 (기본 ⌃⇧↩).
// - Carbon `RegisterEventHotKey` + `kEventHotKeyExclusive`. 입력 모니터링·이벤트 탭·손쉬운 사용 권한이 필요 없습니다.
// - 한 조합만 씁니다. 쓸 수 없으면(macOS 단축키·다른 앱의 독점 등록) 다른 조합으로 바꾸지 않고 이유를 보여 줍니다.
// - 바꿀 때는 새 조합을 먼저 등록하고 성공한 뒤에만 이전 조합을 풉니다. 실패하면 이전 조합이 그대로 동작합니다.
// - 등록은 앱 프로세스에서 한 번(AppDelegate)만 합니다. 테스트·격리 데모·--self-check 는 실제 조합을 등록하지 않습니다.

/// 등록 결과.
enum HotKeyRegistration: Equatable, Sendable {
    case registered(UInt32)
    /// 다른 앱이 같은 조합을 독점 등록해 둠 (eventHotKeyExistsErr).
    case occupied
    case failed(Int32)
}

/// 등록한 조합에서 오는 원시 이벤트.
enum HotKeyEvent: Equatable, Sendable { case pressed, released }

/// 단축키 등록 창구. 실제 앱은 Carbon, 테스트는 가짜를 씁니다. 등록마다 번호를 돌려줍니다.
@MainActor
protocol HotKeyRegistrar: AnyObject {
    /// (등록 번호, 이벤트)
    var onEvent: ((UInt32, HotKeyEvent) -> Void)? { get set }
    /// 독점 등록. 이미 등록한 다른 번호는 건드리지 않습니다.
    func register(_ combo: HotKeyCombo) -> HotKeyRegistration
    func unregister(_ id: UInt32)
}

/// 물리적으로 한 번 누를 때 한 번만 반응하도록: 놓기 전에 다시 오는 누름(누른 채 반복)은 무시합니다.
/// 놓기 이벤트를 잃어도(보안 입력 중 놓음 등) 단축키가 막히지 않도록, 마지막 누름에서 `repeatWindow` 가 지나면 새 누름으로 봅니다.
struct PressEdge: Equatable {
    static let repeatWindow: Duration = .seconds(2)
    private(set) var isDown = false
    private var last: ContinuousClock.Instant?

    /// 새로 누른 것이면 true, 누른 채 다시 온 것이면 false.
    mutating func pressed(at now: ContinuousClock.Instant) -> Bool {
        defer { isDown = true; last = now }
        guard isDown, let last, now - last < Self.repeatWindow else { return true }
        return false
    }

    mutating func released() {
        isDown = false
        last = nil
    }
}

/// 전역 단축키 설정과 상태. 앱 프로세스마다 하나이며(AppModel 이 소유), `activate()` 전에는 아무것도 등록하지 않습니다.
@MainActor
@Observable
final class GlobalShortcut {
    struct Configuration: Equatable, Sendable {
        var defaultCombo: HotKeyCombo
        /// 등록할 수 있는 키 (nil: 모두). 검사용 데모는 검사 전용 키만.
        var allowedKeys: Set<UInt32>?
        var comboKey: String = Keys.combo
        var offKey: String = Keys.off

        static let app = Configuration(defaultCombo: .defaultToggle, allowedKeys: nil,
                                       comboKey: Keys.combo, offKey: Keys.off)
        static let captions = Configuration(defaultCombo: .defaultCaptions, allowedKeys: nil,
                                            comboKey: Keys.captionsCombo, offKey: Keys.captionsOff)
        /// 검사 전용 키 F16–F19. 실제 기본 조합(⌃⇧↩)이나 사용자가 고를 만한 조합과 겹치지 않습니다.
        static let testKeys: Set<UInt32> = [UInt32(kVK_F16), UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19)]
        /// `--demo-hotkey-test`: 기본 ⌃⇧F18, 검사 전용 키만 등록.
        static let hotKeyTest = Configuration(
            defaultCombo: HotKeyCombo(keyCode: UInt32(kVK_F18), modifiers: HotKeyCombo.control | HotKeyCombo.shift),
            allowedKeys: testKeys)
        /// `--demo-hotkey-test --demo-hotkey-real-default`: 처음 실행 기본값만 실제 ⌃⇧↩ (scripts/hotkey-check.sh 의 선택 단계).
        static let hotKeyTestRealDefault = Configuration(defaultCombo: .defaultToggle,
                                                         allowedKeys: testKeys.union([UInt32(kVK_Return)]))
    }

    enum Status: Equatable, Sendable {
        /// 이 프로세스는 등록하지 않음 (격리 데모).
        case notInThisProcess
        /// 앱이 아직 등록하기 전 (또는 종료함).
        case pending
        /// 사용자가 끔.
        case off
        case registered(HotKeyCombo)
        /// 저장된 조합을 등록하지 못함. 다른 조합으로 바꾸지 않습니다.
        case unavailable(HotKeyCombo, ShortcutProblem)
    }

    /// 마지막으로 바꾸려 한 결과 (설정에 한 줄로 보여 줌).
    enum EditResult: Equatable, Sendable {
        case changed(from: HotKeyCombo?, to: HotKeyCombo)
        case unchanged(HotKeyCombo)
        /// 바꾸지 않음. `kept` 는 계속 등록되어 동작하는 조합.
        case rejected(HotKeyCombo, ShortcutProblem, kept: HotKeyCombo?)
        case cancelled(kept: HotKeyCombo?)
    }

    /// 기록 중 상태: 지금 누르고 있는 수정 키(fn 포함)와, 방금 거절한 조합.
    struct Recording: Equatable, Sendable {
        var heldModifiers: UInt32 = 0
        var heldFunction = false
        var rejection: Rejection?
    }

    struct Rejection: Equatable, Sendable {
        let combo: HotKeyCombo
        let problem: ShortcutProblem
        /// 보통 키에 fn(지구본)을 함께 누름 (조합 표기 앞에 "fn").
        var function = false

        @MainActor var symbols: String { (function ? "fn" : "") + combo.symbols }
        @MainActor var spoken: String { (function ? "Function-" : "") + combo.spoken }
    }

    /// 기록 중 키 하나를 받은 결과.
    enum RecorderStep: Equatable, Sendable {
        /// 수정 키만 누름 등: 계속 기다림.
        case waiting
        /// 쓸 수 없는 조합: 이유를 보여 주고 계속 기록.
        case rejected(ShortcutProblem)
        case cancelled
        case changed(HotKeyCombo)
        /// 지금 조합과 같음: 그대로 두고 기록을 끝냄.
        case unchanged(HotKeyCombo)
    }

    /// 단축키를 누른 결과 (기록·검사용).
    enum PressOutcome: Equatable, Sendable {
        case toggled
        case repeatIgnored
        /// 기록 중에 지금 단축키를 누름: 통역은 건드리지 않고 기록만 끝냄.
        case recordedCurrent
    }

    /// 사용자 기본값 키. 이전 빌드(405cae4)의 `globalShortcutOff`·`globalShortcutChoice`(⌃⌥⇧⌘ 후보)는 읽지 않습니다.
    enum Keys {
        static let combo = "toggleShortcut"
        static let off = "toggleShortcutOff"
        static let captionsCombo = "captionsShortcut"
        static let captionsOff = "captionsShortcutOff"
        static let legacy = ["globalShortcutOff", "globalShortcutChoice"]
    }

    /// `--demo-hotkey-test` 가 쓰는 별도 저장소 (실제 앱 app.maju.Maju 와 다른 도메인. scripts/hotkey-check.sh 가 지움).
    nonisolated static let testStoreName = "app.maju.Maju.uidemo.hotkey"

    let configuration: Configuration
    private(set) var status: Status
    private(set) var enabled: Bool
    /// 저장된 선택 (등록되어 있으면 지금 쓰는 조합).
    private(set) var combo: HotKeyCombo
    private(set) var recording: Recording?
    private(set) var lastEdit: EditResult?
    /// 입력 소스가 바뀌면 올라감 (화면 글자를 다시 그리도록).
    private(set) var layoutRevision = 0

    /// 새로 누를 때마다 한 번 불립니다.
    @ObservationIgnored var onPress: (() -> Void)?
    /// 같은 앱의 다른 전역 단축키와 겹치는지 확인하는 훅 (겹치면 해당 단축키 이름 반환).
    @ObservationIgnored var conflictName: ((HotKeyCombo) -> String?)?
    /// 검사용 기록 (격리 데모 `--demo-hotkey-test`).
    @ObservationIgnored var log: ((String) -> Void)?

    @ObservationIgnored private let registrar: HotKeyRegistrar?
    @ObservationIgnored private let store: PreferenceStore
    @ObservationIgnored private let systemShortcuts: () -> [SystemShortcuts.Entry]
    @ObservationIgnored private let clock: () -> ContinuousClock.Instant
    @ObservationIgnored private var registration: (id: UInt32, combo: HotKeyCombo)?
    @ObservationIgnored private var edge = PressEdge()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var layoutObserver: NSObjectProtocol?

    /// - registrar: nil 이면 이 프로세스는 등록하지 않습니다 (격리 데모).
    /// - store: 켜기/끄기와 고른 조합을 저장하는 곳.
    init(registrar: HotKeyRegistrar?,
         configuration: Configuration = .app,
         store: PreferenceStore? = nil,
         systemShortcuts: @escaping () -> [SystemShortcuts.Entry] = SystemShortcuts.current,
         clock: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.registrar = registrar
        self.configuration = configuration
        let store = store ?? Preferences.store
        self.store = store
        self.systemShortcuts = systemShortcuts
        self.clock = clock
        enabled = !store.bool(forKey: configuration.offKey)
        combo = Self.savedCombo(in: store, configuration: configuration)
        status = registrar == nil ? .notInThisProcess : .pending
        registrar?.onEvent = { [weak self] id, event in self?.handle(event, id: id) }
    }

    /// 저장된 조합. 없거나 읽을 수 없거나 지금 규칙에 맞지 않으면 기본 조합.
    static func savedCombo(in store: PreferenceStore, configuration: Configuration) -> HotKeyCombo {
        guard let data = store.data(forKey: configuration.comboKey),
              let saved = try? JSONDecoder().decode(HotKeyCombo.self, from: data),
              ShortcutPolicy.problem(saved) == nil,
              configuration.allowedKeys?.contains(saved.keyCode) ?? true else { return configuration.defaultCombo }
        return saved
    }

    var registeredCombo: HotKeyCombo? { registration?.combo }
    var isDefault: Bool { combo == configuration.defaultCombo }
    var isRecording: Bool { recording != nil }
    /// 기록·기본값·다시 확인을 쓸 수 있는지.
    var canEdit: Bool { active && enabled }
    var canRetry: Bool { if case .unavailable = status { active } else { false } }

    // MARK: - 생명 주기

    /// 앱 시작 때 한 번. 설정에 따라 등록합니다.
    func activate() {
        guard registrar != nil, !active else { return }
        active = true
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutRevision &+= 1 }
        }
        apply()
    }

    /// 앱 종료 때: 등록을 풀고 더 이상 반응하지 않습니다.
    func shutdown() {
        guard registrar != nil else { return }
        active = false
        recording = nil
        releaseRegistration()
        if let layoutObserver { DistributedNotificationCenter.default().removeObserver(layoutObserver) }
        layoutObserver = nil
        status = .pending
        log?("종료: 등록 해제")
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        if recording != nil { cancelRecording() }
        enabled = on
        store.set(on ? nil : true, forKey: configuration.offKey)
        lastEdit = nil
        apply()
    }

    /// 다시 확인: 다른 앱이 조합을 놓았거나 macOS 단축키를 바꾼 뒤 저장된 조합을 다시 등록합니다.
    func retry() {
        guard canRetry else { return }
        lastEdit = nil
        apply()
    }

    // MARK: - 바꾸기

    /// 새 조합으로 바꿉니다. 새 조합을 먼저 등록하고 성공하면 이전 조합을 풀고 저장합니다.
    /// 실패하면 아무것도 바꾸지 않습니다 (이전 조합은 계속 등록되어 동작).
    @discardableResult
    func change(to new: HotKeyCombo) -> EditResult {
        let result = attemptChange(to: new)
        lastEdit = result
        return result
    }

    /// 기본 조합으로 되돌립니다 (바꾸기와 같은 규칙: 실패하면 지금 조합 유지).
    @discardableResult
    func resetToDefault() -> EditResult {
        if recording != nil { cancelRecording() }
        return change(to: configuration.defaultCombo)
    }

    private func attemptChange(to new: HotKeyCombo) -> EditResult {
        let kept = registration?.combo
        guard active, enabled, let registrar else { return .rejected(new, .notActive, kept: kept) }
        if let problem = ShortcutPolicy.problem(new) {
            log?("바꾸지 않음: \(new.symbols) \(ShortcutText.problem(problem))")
            return .rejected(new, problem, kept: kept)
        }
        if let name = conflictName?(new) {
            let problem = ShortcutProblem.majuShortcut(name)
            log?("바꾸지 않음: \(new.symbols) \(ShortcutText.problem(problem))")
            return .rejected(new, problem, kept: kept)
        }
        if new == combo, kept == new {
            log?("그대로: \(new.symbols)")
            return .unchanged(new)
        }
        switch register(new, with: registrar) {
        case .failure(let problem):
            log?("바꾸지 않음: \(new.symbols) \(ShortcutText.problem(problem))"
                 + (kept.map { " · \($0.symbols) 계속 사용 중" } ?? ""))
            return .rejected(new, problem, kept: kept)
        case .success(let id):
            let old = registration
            registration = (id, new)
            if let old { registrar.unregister(old.id) }
            edge.released()
            let previous = combo
            combo = new
            store.set(new == configuration.defaultCombo ? nil : try? JSONEncoder().encode(new), forKey: configuration.comboKey)
            status = .registered(new)
            log?("바꿈: \(previous.symbols) → \(new.symbols)" + (old != nil ? " (새 조합 등록 뒤 이전 조합 해제)" : ""))
            return .changed(from: old?.combo, to: new)
        }
    }

    // MARK: - 기록

    func beginRecording() {
        guard canEdit, recording == nil else { return }
        recording = Recording()
        lastEdit = nil
        log?("기록 시작")
    }

    func cancelRecording() {
        guard recording != nil else { return }
        recording = nil
        lastEdit = .cancelled(kept: registration?.combo)
        log?("기록 취소" + (registration.map { " · \($0.combo.symbols) 계속 사용 중" } ?? ""))
    }

    /// 기록 중 누르고 있는 수정 키 (화면에 "fn⌃⇧…" 로 보여 줌).
    func recorderModifiersChanged(_ modifiers: UInt32, function: Bool = false) {
        guard recording != nil else { return }
        recording?.heldModifiers = modifiers & HotKeyCombo.modifierMask
        recording?.heldFunction = function
    }

    /// 기록 중 받은 키 하나 (앱 안 키 입력만. 다른 앱이나 macOS 가 가로챈 조합은 여기까지 오지 않습니다).
    /// - function: 이 키 입력에 fn(지구본, AppKit `.function`) 표시가 있는지. 기능 키·방향 키는 늘 붙어 오므로 무시하고,
    ///   글자·Return 같은 보통 키에서는 거절합니다 (Carbon 단축키는 fn 을 구분하지 못해 누른 것과 다른 조합이 등록되므로).
    @discardableResult
    func recorderKeyDown(keyCode: UInt32, modifiers: UInt32, function: Bool = false) -> RecorderStep {
        guard recording != nil else { return .waiting }
        let candidate = HotKeyCombo(keyCode: keyCode, modifiers: modifiers)
        if keyCode == UInt32(kVK_Escape), candidate.modifiers == 0 {
            cancelRecording()
            return .cancelled
        }
        if KeyNames.modifierKeys.contains(keyCode) { return .waiting }
        if function, !KeyNames.intrinsicFunctionKeys.contains(keyCode) {
            let rejection = Rejection(combo: candidate, problem: .functionModifier, function: true)
            recording?.rejection = rejection
            log?("바꾸지 않음: \(rejection.symbols) \(ShortcutText.problem(.functionModifier))"
                 + (registration.map { " · \($0.combo.symbols) 계속 사용 중" } ?? ""))
            return .rejected(.functionModifier)
        }
        let result = attemptChange(to: candidate)
        switch result {
        case .changed(_, let to):
            recording = nil
            lastEdit = result
            // 기록한 키를 아직 누르고 있음: 방금 등록한 조합으로 들어오는 자동 반복이 통역을 바꾸지 않도록
            // 눌린 상태로 둡니다 (놓으면 풀리고, 놓기를 못 받아도 2초 뒤 풀림).
            _ = edge.pressed(at: clock())
            return .changed(to)
        case .unchanged(let same):
            recording = nil
            lastEdit = result
            return .unchanged(same)
        case .rejected(_, let problem, _):
            recording?.rejection = Rejection(combo: candidate, problem: problem)
            return .rejected(problem)
        case .cancelled:
            return .waiting
        }
    }

    // MARK: - 누름

    @discardableResult
    func handle(_ event: HotKeyEvent, id: UInt32) -> PressOutcome? {
        guard active, let registration, registration.id == id else { return nil }
        switch event {
        case .released:
            edge.released()
            log?("놓음")
            return nil
        case .pressed:
            if recording != nil {
                // 기록 중 지금 조합을 누름: 통역을 건드리지 않고 "그대로"로 기록을 끝냅니다.
                _ = edge.pressed(at: clock())
                recording = nil
                lastEdit = .unchanged(registration.combo)
                log?("기록 중 지금 단축키를 누름: 그대로 \(registration.combo.symbols)")
                return .recordedCurrent
            }
            guard edge.pressed(at: clock()) else {
                log?("누른 채 반복: 무시")
                return .repeatIgnored
            }
            onPress?()
            return .toggled
        }
    }

    // MARK: - 내부

    private func apply() {
        guard let registrar, active else { return }
        releaseRegistration()
        guard enabled else {
            status = .off
            log?("꺼짐: 등록 해제")
            return
        }
        switch register(combo, with: registrar) {
        case .success(let id):
            registration = (id, combo)
            status = .registered(combo)
            log?("등록: \(combo.symbols)")
        case .failure(let problem):
            status = .unavailable(combo, problem)
            log?("등록하지 못함: \(combo.symbols) \(ShortcutText.problem(problem))")
        }
    }

    private func releaseRegistration() {
        if let registration { registrar?.unregister(registration.id) }
        registration = nil
        edge.released()
    }

    private enum Attempt { case success(UInt32), failure(ShortcutProblem) }

    /// macOS 단축키와 겹치면 시도하지 않고, 검사용 데모는 검사 전용 키만, 그다음 독점 등록.
    private func register(_ combo: HotKeyCombo, with registrar: HotKeyRegistrar) -> Attempt {
        if SystemShortcuts.conflicts(combo, in: systemShortcuts()) { return .failure(.macOSShortcut) }
        if let name = conflictName?(combo) { return .failure(.majuShortcut(name)) }
        if let allowed = configuration.allowedKeys, !allowed.contains(combo.keyCode) { return .failure(.testKeysOnly) }
        switch registrar.register(combo) {
        case .registered(let id): return .success(id)
        case .occupied: return .failure(.otherApp)
        case .failed(let code): return .failure(.failed(code))
        }
    }
}

/// 전역 단축키 화면 문구 (설정, 메뉴 막대 창, 메뉴, 도움말이 같이 씀).
@MainActor
enum ShortcutText {
    static func problem(_ p: ShortcutProblem) -> String { problem(p, lang: AppLanguage.active) }

    static func problem(_ p: ShortcutProblem, lang: AppLanguage) -> String {
        switch p {
        case .needsModifiers:
            lang.t("⌃ 또는 ⌘ 를 포함해 수정 키를 두 개 이상 누르세요 (두 키 조합은 ⌃↩ 만. 그 밖에는 글자 입력·다른 앱 명령과 겹침)",
                   "Use at least two modifiers including ⌃ or ⌘ (only ⌃↩ is allowed with two keys; others conflict with typing or app commands)")
        case .majuShortcut(let name):
            lang.t("마주 안 단축키와 같음 (\(name))", "Already used in Maju (\(name))")
        case .standardShortcut(let name):
            lang.t("macOS 표준 단축키와 같음 (\(name))", "Conflicts with standard macOS shortcut (\(name))")
        case .macOSShortcut:
            lang.t("macOS 키보드 단축키에서 사용 중", "In use by a macOS keyboard shortcut")
        case .otherApp:
            lang.t("다른 앱이 이미 독점 등록함", "Already registered exclusively by another app")
        case .failed(let code):
            lang.t("등록 실패 (오류 \(code))", "Registration failed (error \(code))")
        case .testKeysOnly:
            lang.t("검사용 데모는 F16–F19 만 등록함", "Test demo only registers F16–F19")
        case .notActive:
            lang.t("단축키가 꺼져 있음", "Shortcut is turned off")
        case .unsupportedKey:
            lang.t("단축키로 쓸 수 없는 키", "Key cannot be used in a shortcut")
        case .functionModifier:
            lang.t("fn(지구본)을 함께 누른 조합은 쓸 수 없음 (fn 없이 누르세요)",
                   "Combinations with fn (Globe) are not supported (press without fn)")
        }
    }

    /// 설정의 상태 한 줄.
    static func status(_ s: GlobalShortcut.Status) -> String { status(s, lang: AppLanguage.active) }

    static func status(_ s: GlobalShortcut.Status, lang: AppLanguage) -> String {
        switch s {
        case .notInThisProcess: lang.t("격리 데모: 등록하지 않음", "Isolated demo: not registered")
        case .pending: lang.t("확인 중…", "Checking…")
        case .off: lang.t("꺼짐", "Off")
        case .registered(let combo): lang.t("\(combo.symbols) 사용 중", "Active (\(combo.symbols))")
        case .unavailable(let combo, let p):
            lang.t("\(combo.symbols) 등록하지 못함: \(problem(p, lang: lang))",
                   "Could not register \(combo.symbols): \(problem(p, lang: lang))")
        }
    }

    /// 마지막으로 바꾸려 한 결과.
    static func edit(_ e: GlobalShortcut.EditResult) -> String { edit(e, lang: AppLanguage.active) }

    static func edit(_ e: GlobalShortcut.EditResult, lang: AppLanguage) -> String {
        switch e {
        case .changed(let from, let to):
            lang.t("바꿈: ", "Changed: ") + (from.map { "\($0.symbols) → " } ?? "") + to.symbols
        case .unchanged(let c):
            lang.t("그대로: 이미 \(c.symbols) 사용 중", "Unchanged: already using \(c.symbols)")
        case .rejected(let c, let p, let kept):
            lang.t("바꾸지 않음: \(c.symbols) — \(problem(p, lang: lang))" + (kept.map { ". \($0.symbols) 계속 사용 중" } ?? ""),
                   "Not changed: \(c.symbols) — \(problem(p, lang: lang))" + (kept.map { ". Keeping \($0.symbols)" } ?? ""))
        case .cancelled(let kept):
            lang.t("기록 취소" + (kept.map { ". \($0.symbols) 계속 사용 중" } ?? ""),
                   "Recording cancelled" + (kept.map { ". Keeping \($0.symbols)" } ?? ""))
        }
    }

    /// 메뉴 막대 창의 한 줄. 끈 경우에는 보이지 않습니다.
    static func menuLine(_ s: GlobalShortcut.Status) -> String? { menuLine(s, lang: AppLanguage.active) }

    static func menuLine(_ s: GlobalShortcut.Status, lang: AppLanguage) -> String? {
        switch s {
        case .registered(let combo): lang.t("다른 앱에서도 \(combo.symbols)", "Global shortcut: \(combo.symbols)")
        case .unavailable(let combo, _):
            lang.t("전역 단축키 \(combo.symbols) 등록하지 못함", "Global shortcut \(combo.symbols) unavailable")
        case .notInThisProcess: lang.t("격리 데모: 전역 단축키 없음", "Isolated demo: no global shortcut")
        case .pending, .off: nil
        }
    }

    /// "통역" 메뉴의 안내 항목 (누를 수 없음).
    static func commandMenuItem(_ s: GlobalShortcut.Status) -> String { commandMenuItem(s, lang: AppLanguage.active) }

    static func commandMenuItem(_ s: GlobalShortcut.Status, lang: AppLanguage) -> String {
        switch s {
        case .registered(let combo): lang.t("다른 앱에서도: \(combo.symbols)", "Global Shortcut: \(combo.symbols)")
        case .unavailable(let combo, _):
            lang.t("전역 단축키 \(combo.symbols): 등록하지 못함", "Global Shortcut \(combo.symbols): Unavailable")
        case .off: lang.t("전역 단축키: 꺼짐", "Global Shortcut: Off")
        case .notInThisProcess: lang.t("전역 단축키: 격리 데모라 없음", "Global Shortcut: Disabled in Demo")
        case .pending: lang.t("전역 단축키: 확인 중…", "Global Shortcut: Checking…")
        }
    }

    /// 자막 창 단축키 표기 (예: "⌃⇧K"). 꺼져 있으면 nil.
    static func captionsShortcutSymbol(_ shortcut: GlobalShortcut) -> String? {
        switch shortcut.status {
        case .registered(let combo): combo.symbols
        case .notInThisProcess, .pending: shortcut.enabled ? shortcut.combo.symbols : nil
        case .off, .unavailable: nil
        }
    }

    /// 시작/정지 버튼 도움말.
    static func help(_ s: GlobalShortcut.Status) -> String { help(s, lang: AppLanguage.active) }

    static func help(_ s: GlobalShortcut.Status, lang: AppLanguage) -> String {
        if case .registered(let combo) = s {
            return lang.t("연속 통역 시작/정지 (⌘↩ · 다른 앱에서도 \(combo.symbols))",
                          "Start/Stop interpreting (⌘↩ · Global \(combo.symbols))")
        }
        return lang.t("연속 통역 시작/정지 (⌘↩)", "Start/Stop interpreting (⌘↩)")
    }

    /// 시작/정지 버튼 VoiceOver 힌트.
    static func accessibilityHint(_ s: GlobalShortcut.Status) -> String { accessibilityHint(s, lang: AppLanguage.active) }

    static func accessibilityHint(_ s: GlobalShortcut.Status, lang: AppLanguage) -> String {
        if case .registered(let combo) = s {
            return lang.t("단축키 Command-Return. 다른 앱에서도 \(combo.spoken)",
                          "Shortcut Command-Return. Global shortcut \(combo.spoken)")
        }
        return lang.t("단축키 Command-Return", "Shortcut Command-Return")
    }
}
