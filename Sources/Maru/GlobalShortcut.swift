import Carbon.HIToolbox
import Foundation
import Observation

// 다른 앱을 쓰는 중에도 연속 통역을 시작/정지하는 전역 단축키.
// - Carbon `RegisterEventHotKey` + `kEventHotKeyExclusive` 로 등록합니다. 입력 모니터링·이벤트 탭·손쉬운 사용 권한이 필요 없습니다.
// - 후보를 차례로 시도합니다: macOS 키보드 단축키에 켜져 있는 조합은 등록하지 않고 건너뛰고,
//   다른 앱이 이미 독점 등록한 조합(eventHotKeyExistsErr)이면 다음 후보로 넘어갑니다.
// - 등록은 앱 프로세스에서 한 번(AppDelegate)만 합니다. 테스트·격리 데모·--self-check 는 실제 조합을 등록하지 않습니다.

/// 키 조합 하나 (Carbon 가상 키 코드 + Carbon 수정 키).
struct HotKeyCombo: Hashable, Sendable, Identifiable {
    /// 설정에 저장하는 이름. 바꾸지 않습니다.
    let id: String
    let keyCode: UInt32
    let modifiers: UInt32
    /// 화면 기호 (예: "↩", "M").
    let keySymbol: String
    /// VoiceOver 이름 (예: "Return").
    let keyName: String

    static let hyper = UInt32(controlKey | optionKey | shiftKey | cmdKey)

    /// "⌃⌥⇧⌘↩" (Apple 표기 순서: Control, Option, Shift, Command).
    var symbols: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keySymbol
    }

    /// "Control-Option-Shift-Command-Return"
    var spoken: String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("Shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("Command") }
        return (parts + [keyName]).joined(separator: "-")
    }
}

enum ShortcutCatalog {
    /// 실제 앱의 후보 (앞에서부터 시도). 네 수정 키를 모두 쓰는 드문 조합이고, 앱 안 단축키(⌘↩ 등)와 겹치지 않습니다.
    static let candidates: [HotKeyCombo] = [
        HotKeyCombo(id: "hyper-return", keyCode: UInt32(kVK_Return), modifiers: HotKeyCombo.hyper,
                    keySymbol: "↩", keyName: "Return"),
        HotKeyCombo(id: "hyper-m", keyCode: UInt32(kVK_ANSI_M), modifiers: HotKeyCombo.hyper,
                    keySymbol: "M", keyName: "M"),
        HotKeyCombo(id: "hyper-j", keyCode: UInt32(kVK_ANSI_J), modifiers: HotKeyCombo.hyper,
                    keySymbol: "J", keyName: "J"),
    ]

    /// 격리 데모의 OS 수준 검사(`--ui-demo --demo-hotkey-test`) 전용. 실제 후보와 겹치지 않으므로
    /// 실행 중인 실제 마루의 단축키를 빼앗지 않습니다 (scripts/hotkey-check.sh).
    static let testCandidates: [HotKeyCombo] = [
        HotKeyCombo(id: "test-f17", keyCode: UInt32(kVK_F17), modifiers: HotKeyCombo.hyper, keySymbol: "F17", keyName: "F17"),
        HotKeyCombo(id: "test-f18", keyCode: UInt32(kVK_F18), modifiers: HotKeyCombo.hyper, keySymbol: "F18", keyName: "F18"),
        HotKeyCombo(id: "test-f19", keyCode: UInt32(kVK_F19), modifiers: HotKeyCombo.hyper, keySymbol: "F19", keyName: "F19"),
    ]
}

/// macOS 키보드 단축키(시스템 설정 › 키보드 › 키보드 단축키)와 겹치는지. 읽기만 하며 권한이 필요 없습니다.
enum SystemShortcuts {
    struct Entry: Equatable, Sendable {
        var keyCode: UInt32
        var modifiers: UInt32
        var enabled: Bool
    }

    /// Carbon 수정 키 네 개. fn 비트(기능 키·화살표에 붙음)는 비교하지 않습니다.
    static let modifierMask = UInt32(cmdKey | shiftKey | optionKey | controlKey)

    /// 지금 정의된 macOS 단축키 (`CopySymbolicHotKeys`, 수정 키는 Carbon 형식).
    static func current() -> [Entry] {
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr,
              let list = array?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let code = (d[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value,
                  let mods = (d[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value else { return nil }
            let enabled = (d[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue ?? false
            return Entry(keyCode: code, modifiers: mods, enabled: enabled)
        }
    }

    /// 켜져 있는 macOS 단축키 중 같은 키·같은 수정 키 조합이 있는지.
    static func conflicts(_ combo: HotKeyCombo, in entries: [Entry]) -> Bool {
        entries.contains {
            $0.enabled && $0.keyCode == combo.keyCode
                && ($0.modifiers & modifierMask) == (combo.modifiers & modifierMask)
        }
    }
}

/// 등록 결과.
enum HotKeyRegistration: Equatable, Sendable {
    case registered
    /// 다른 앱이 같은 조합을 독점 등록해 둠 (eventHotKeyExistsErr).
    case occupied
    case failed(Int32)
}

/// 등록한 조합에서 오는 원시 이벤트.
enum HotKeyEvent: Equatable, Sendable { case pressed, released }

/// 단축키 등록 창구. 실제 앱은 Carbon, 테스트는 가짜를 씁니다. 한 번에 조합 하나만 등록합니다.
@MainActor
protocol HotKeyRegistrar: AnyObject {
    var onEvent: ((HotKeyEvent) -> Void)? { get set }
    /// 이전 조합을 먼저 해제하고 새 조합을 독점 등록합니다.
    func register(_ combo: HotKeyCombo) -> HotKeyRegistration
    func unregister()
}

/// 물리적으로 한 번 누를 때 한 번만 반응하도록: 놓기 전까지 다시 오는 누름(누른 채 반복)은 무시합니다.
struct PressEdge: Equatable {
    private(set) var isDown = false

    /// 새로 누른 것이면 true, 누른 채 다시 온 것이면 false.
    mutating func pressed() -> Bool {
        defer { isDown = true }
        return !isDown
    }

    mutating func released() { isDown = false }
}

/// 전역 단축키 설정과 상태. 앱 프로세스마다 하나이며(AppModel 이 소유), `activate()` 전에는 아무것도 등록하지 않습니다.
@MainActor
@Observable
final class GlobalShortcut {
    enum Choice: Hashable, Sendable {
        /// 후보를 차례로 시도 (기본).
        case automatic
        /// 이 조합만 시도. 쓸 수 없으면 다른 조합으로 바꾸지 않고 "등록하지 못함"으로 둡니다.
        case fixed(String)
    }

    enum SkipReason: Equatable, Sendable {
        case macOSShortcut
        case otherApp
        case failed(Int32)
    }

    struct Skip: Equatable, Sendable {
        let combo: HotKeyCombo
        let reason: SkipReason
    }

    enum Status: Equatable, Sendable {
        /// 이 프로세스는 등록하지 않음 (격리 데모).
        case notInThisProcess
        /// 앱이 아직 등록하기 전.
        case pending
        /// 사용자가 끔.
        case off
        case registered(HotKeyCombo, skipped: [Skip])
        case unavailable([Skip])
    }

    /// 단축키를 누른 결과 (기록·검사용).
    enum PressOutcome: Equatable, Sendable {
        case toggled
        case repeatIgnored
    }

    let candidates: [HotKeyCombo]
    private(set) var status: Status
    private(set) var enabled: Bool
    private(set) var choice: Choice

    /// 새로 누를 때마다 한 번 불립니다.
    @ObservationIgnored var onPress: (() -> Void)?
    /// 검사용 기록 (격리 데모 `--demo-hotkey-test`).
    @ObservationIgnored var log: ((String) -> Void)?

    @ObservationIgnored private let registrar: HotKeyRegistrar?
    @ObservationIgnored private let systemShortcuts: () -> [SystemShortcuts.Entry]
    @ObservationIgnored private var edge = PressEdge()
    @ObservationIgnored private var active = false

    /// - registrar: nil 이면 이 프로세스는 등록하지 않습니다 (격리 데모).
    init(registrar: HotKeyRegistrar?, candidates: [HotKeyCombo] = ShortcutCatalog.candidates,
         systemShortcuts: @escaping () -> [SystemShortcuts.Entry] = SystemShortcuts.current) {
        self.registrar = registrar
        self.candidates = candidates
        self.systemShortcuts = systemShortcuts
        enabled = !Preferences.globalShortcutOff
        let saved = Preferences.globalShortcutChoice
        choice = saved.flatMap { id in candidates.contains { $0.id == id } ? .fixed(id) : nil } ?? .automatic
        status = registrar == nil ? .notInThisProcess : .pending
        registrar?.onEvent = { [weak self] event in self?.handle(event) }
    }

    var registeredCombo: HotKeyCombo? {
        if case .registered(let combo, _) = status { combo } else { nil }
    }

    /// 앱 시작 때 한 번. 설정에 따라 등록합니다.
    func activate() {
        guard registrar != nil else { return }
        active = true
        apply()
    }

    /// 앱 종료 때: 등록을 풀고 더 이상 반응하지 않습니다.
    func shutdown() {
        guard let registrar else { return }
        active = false
        registrar.unregister()
        edge.released()
        status = .pending
        log?("종료: 등록 해제")
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        Preferences.globalShortcutOff = !on
        apply()
    }

    func setChoice(_ newChoice: Choice) {
        choice = newChoice
        if case .fixed(let id) = newChoice { Preferences.globalShortcutChoice = id } else { Preferences.globalShortcutChoice = nil }
        apply()
    }

    /// 다시 확인: 다른 앱이 조합을 놓았거나 macOS 단축키를 바꾼 뒤 처음 후보부터 다시 시도합니다.
    func retry() { apply() }

    /// 지금 조합이 첫 후보가 아니거나 등록하지 못했을 때만 다시 확인할 이유가 있습니다.
    var canRetry: Bool {
        switch status {
        case .unavailable: true
        case .registered(_, let skipped): !skipped.isEmpty
        default: false
        }
    }

    // MARK: - 내부

    private func apply() {
        guard let registrar, active else { return }
        // 바꾸기 전에 늘 이전 등록을 먼저 풉니다 (한 번에 하나).
        registrar.unregister()
        edge.released()
        guard enabled else {
            status = .off
            log?("꺼짐: 등록 해제")
            return
        }
        let tries: [HotKeyCombo] = switch choice {
        case .automatic: candidates
        case .fixed(let id): candidates.filter { $0.id == id }
        }
        let system = systemShortcuts()
        var skipped: [Skip] = []
        for combo in tries {
            if SystemShortcuts.conflicts(combo, in: system) {
                skipped.append(Skip(combo: combo, reason: .macOSShortcut))
                continue
            }
            switch registrar.register(combo) {
            case .registered:
                status = .registered(combo, skipped: skipped)
                log?("등록: \(combo.symbols)" + (skipped.isEmpty ? "" : " (건너뜀: \(ShortcutText.skips(skipped)))"))
                return
            case .occupied:
                skipped.append(Skip(combo: combo, reason: .otherApp))
            case .failed(let code):
                skipped.append(Skip(combo: combo, reason: .failed(code)))
            }
        }
        status = .unavailable(skipped)
        log?("등록하지 못함: \(ShortcutText.skips(skipped))")
    }

    @discardableResult
    func handle(_ event: HotKeyEvent) -> PressOutcome? {
        switch event {
        case .released:
            edge.released()
            log?("놓음")
            return nil
        case .pressed:
            guard active, registeredCombo != nil else { return nil }
            guard edge.pressed() else {
                log?("누른 채 반복: 무시")
                return .repeatIgnored
            }
            onPress?()
            return .toggled
        }
    }
}

/// 전역 단축키 화면 문구 (설정, 메뉴 막대 창, 도움말이 같이 씀).
enum ShortcutText {
    static func reason(_ r: GlobalShortcut.SkipReason) -> String {
        switch r {
        case .macOSShortcut: "macOS 키보드 단축키에서 사용 중"
        case .otherApp: "다른 앱이 이미 등록함"
        case .failed(let code): "등록 실패 (\(code))"
        }
    }

    static func skips(_ list: [GlobalShortcut.Skip]) -> String {
        list.map { "\($0.combo.symbols) \(reason($0.reason))" }.joined(separator: " · ")
    }

    /// 설정의 상태 한 줄.
    static func status(_ s: GlobalShortcut.Status) -> String {
        switch s {
        case .notInThisProcess: "격리 데모: 등록하지 않음"
        case .pending: "확인 중…"
        case .off: "꺼짐"
        case .registered(let combo, _): "\(combo.symbols) 사용 중"
        case .unavailable: "등록하지 못함"
        }
    }

    /// 메뉴 막대 창의 한 줄. 끈 경우에는 보이지 않습니다.
    static func menuLine(_ s: GlobalShortcut.Status) -> String? {
        switch s {
        case .registered(let combo, _): "다른 앱에서도 \(combo.symbols)"
        case .unavailable: "전역 단축키를 등록하지 못함"
        case .notInThisProcess: "격리 데모: 전역 단축키 없음"
        case .pending, .off: nil
        }
    }

    /// 시작/정지 버튼 도움말.
    static func help(_ s: GlobalShortcut.Status) -> String {
        if let combo = registered(s) { return "연속 통역 시작/정지 (⌘↩ · 다른 앱에서도 \(combo.symbols))" }
        return "연속 통역 시작/정지 (⌘↩)"
    }

    /// 시작/정지 버튼 VoiceOver 힌트.
    static func accessibilityHint(_ s: GlobalShortcut.Status) -> String {
        if let combo = registered(s) { return "단축키 Command-Return. 다른 앱에서도 \(combo.spoken)" }
        return "단축키 Command-Return"
    }

    private static func registered(_ s: GlobalShortcut.Status) -> HotKeyCombo? {
        if case .registered(let combo, _) = s { combo } else { nil }
    }
}
