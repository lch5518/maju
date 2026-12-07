import Carbon.HIToolbox
import Foundation
@testable import Maru
import MaruCore
import Testing

/// 가짜 등록 창구: Carbon 을 부르지 않고 등록·해제 순서와 다른 앱 점유를 흉내 냅니다.
@MainActor
private final class FakeRegistrar: HotKeyRegistrar {
    var onEvent: ((HotKeyEvent) -> Void)?
    /// 다른 앱이 독점 등록해 둔 조합.
    var occupied: Set<String> = []
    var failing: [String: Int32] = [:]
    private(set) var current: HotKeyCombo?
    private(set) var calls: [String] = []

    func register(_ combo: HotKeyCombo) -> HotKeyRegistration {
        unregister()
        calls.append("try \(combo.id)")
        if occupied.contains(combo.id) { return .occupied }
        if let code = failing[combo.id] { return .failed(code) }
        current = combo
        calls.append("register \(combo.id)")
        return .registered
    }

    func unregister() {
        if let current { calls.append("unregister \(current.id)") }
        current = nil
    }

    func press() { onEvent?(.pressed) }
    func release() { onEvent?(.released) }
}

@MainActor
private func withVolatilePreferences<T>(_ seed: [String: Any] = [:], _ body: () async throws -> T) async rethrows -> T {
    let saved = Preferences.store
    Preferences.store = .volatile(seed)
    defer { Preferences.store = saved }
    return try await body()
}

private let real = ShortcutCatalog.candidates

@Suite("전역 단축키 조합")
struct ShortcutCatalogTests {
    @Test("기본은 ⌃⌥⇧⌘↩, 대안은 ⌃⌥⇧⌘M · ⌃⌥⇧⌘J. 모두 네 수정 키를 써서 앱 안 단축키(⌘↩ 등)와 겹치지 않음")
    func candidates() {
        #expect(real.map(\.symbols) == ["⌃⌥⇧⌘↩", "⌃⌥⇧⌘M", "⌃⌥⇧⌘J"])
        #expect(real.first?.keyCode == UInt32(kVK_Return))
        #expect(real.allSatisfy { $0.modifiers == HotKeyCombo.hyper })
        #expect(Set(real.map(\.id)).count == real.count)
        #expect(real.first?.spoken == "Control-Option-Shift-Command-Return")
    }

    @Test("검사 전용 조합은 실제 후보와 키가 겹치지 않음 (실행 중인 실제 마루의 단축키를 빼앗지 않음)")
    func testCandidatesDisjoint() {
        let realKeys = Set(real.map { "\($0.keyCode)-\($0.modifiers)" })
        let testKeys = Set(ShortcutCatalog.testCandidates.map { "\($0.keyCode)-\($0.modifiers)" })
        #expect(realKeys.isDisjoint(with: testKeys))
        #expect(ShortcutCatalog.testCandidates.map(\.symbols) == ["⌃⌥⇧⌘F17", "⌃⌥⇧⌘F18", "⌃⌥⇧⌘F19"])
        #expect(Set(real.map(\.id)).isDisjoint(with: ShortcutCatalog.testCandidates.map(\.id)))
    }

    @Test("macOS 단축키 비교: 켜진 것만, 같은 키와 같은 수정 키 네 개만 겹침 (fn 비트는 무시)")
    func systemConflicts() {
        let ret = real[0]
        typealias E = SystemShortcuts.Entry
        let ctrlReturn = E(keyCode: UInt32(kVK_Return), modifiers: UInt32(controlKey), enabled: true)
        #expect(!SystemShortcuts.conflicts(ret, in: [ctrlReturn]))
        #expect(SystemShortcuts.conflicts(ret, in: [E(keyCode: UInt32(kVK_Return), modifiers: HotKeyCombo.hyper, enabled: true)]))
        #expect(!SystemShortcuts.conflicts(ret, in: [E(keyCode: UInt32(kVK_Return), modifiers: HotKeyCombo.hyper, enabled: false)]))
        #expect(SystemShortcuts.conflicts(ret, in: [E(keyCode: UInt32(kVK_Return), modifiers: HotKeyCombo.hyper | 0x20000, enabled: true)]))
        #expect(!SystemShortcuts.conflicts(ret, in: [E(keyCode: UInt32(kVK_ANSI_M), modifiers: HotKeyCombo.hyper, enabled: true)]))
    }

    @Test("이 Mac의 실제 macOS 단축키 목록을 읽을 수 있음 (읽기만, 등록 없음)")
    func readsSystemShortcuts() {
        #expect(!SystemShortcuts.current().isEmpty)
    }

    @Test("누름 경계: 놓기 전에 다시 오는 누름(누른 채 반복)은 새 누름이 아님")
    func pressEdge() {
        var edge = PressEdge()
        var results: [Bool] = []
        results.append(edge.pressed())
        results.append(edge.pressed())
        results.append(edge.pressed())
        edge.released()
        results.append(edge.pressed())
        #expect(results == [true, false, false, true])
    }
}

@MainActor
@Suite("전역 단축키 등록", .serialized)
struct GlobalShortcutTests {
    @Test("만들기만 해서는 아무것도 등록하지 않음 (앱 시작 때 activate 해야 등록)")
    func noRegistrationBeforeActivate() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            #expect(shortcut.status == .pending)
            #expect(fake.calls.isEmpty)
        }
    }

    @Test("기본: 첫 후보 ⌃⌥⇧⌘↩ 등록")
    func registersDefault() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            #expect(shortcut.status == .registered(real[0], skipped: []))
            #expect(fake.current == real[0])
            #expect(!shortcut.canRetry)
        }
    }

    @Test("다른 앱이 ⌃⌥⇧⌘↩ 을 독점 등록했으면 ⌃⌥⇧⌘M 으로, 건너뛴 이유를 남김")
    func fallsBackWhenOccupied() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            fake.occupied = ["hyper-return"]
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            #expect(shortcut.status == .registered(real[1], skipped: [.init(combo: real[0], reason: .otherApp)]))
            #expect(shortcut.canRetry)
            #expect(ShortcutText.menuLine(shortcut.status) == "다른 앱에서도 ⌃⌥⇧⌘M")
        }
    }

    @Test("macOS 키보드 단축키에 켜져 있는 조합은 등록을 시도조차 하지 않고 건너뜀")
    func skipsSystemShortcut() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let system = [SystemShortcuts.Entry(keyCode: UInt32(kVK_Return), modifiers: HotKeyCombo.hyper, enabled: true)]
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { system })
            shortcut.activate()
            #expect(shortcut.status == .registered(real[1], skipped: [.init(combo: real[0], reason: .macOSShortcut)]))
            #expect(!fake.calls.contains("try hyper-return"))
        }
    }

    @Test("후보를 모두 쓸 수 없으면 '등록하지 못함'과 조합별 이유, 아무것도 등록하지 않음")
    func unavailable() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            fake.occupied = ["hyper-return", "hyper-m"]
            fake.failing = ["hyper-j": -50]
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            #expect(shortcut.status == .unavailable([.init(combo: real[0], reason: .otherApp),
                                                     .init(combo: real[1], reason: .otherApp),
                                                     .init(combo: real[2], reason: .failed(-50))]))
            #expect(fake.current == nil)
            #expect(ShortcutText.status(shortcut.status) == "등록하지 못함")
            #expect(ShortcutText.menuLine(shortcut.status) == "전역 단축키를 등록하지 못함")
            #expect(ShortcutText.help(shortcut.status) == "연속 통역 시작/정지 (⌘↩)")
        }
    }

    @Test("직접 고른 조합을 다른 앱이 쓰고 있으면 다른 조합으로 몰래 바꾸지 않음")
    func fixedChoiceDoesNotFallBack() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            fake.occupied = ["hyper-m"]
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            shortcut.setChoice(.fixed("hyper-m"))
            #expect(shortcut.status == .unavailable([.init(combo: real[1], reason: .otherApp)]))
            #expect(fake.current == nil)
            #expect(Preferences.globalShortcutChoice == "hyper-m")
            shortcut.setChoice(.fixed("hyper-j"))
            #expect(shortcut.status == .registered(real[2], skipped: []))
        }
    }

    @Test("조합을 바꾸면 이전 조합을 먼저 해제하고 새 조합을 등록 (한 번에 하나)")
    func changeUnregistersFirst() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            shortcut.setChoice(.fixed("hyper-j"))
            #expect(fake.calls == ["try hyper-return", "register hyper-return", "unregister hyper-return",
                                   "try hyper-j", "register hyper-j"])
            #expect(fake.current == real[2])
        }
    }

    @Test("끄면 해제하고 설정에 남김, 다시 켜면 다시 등록")
    func disable() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            shortcut.setEnabled(false)
            #expect(shortcut.status == .off)
            #expect(fake.current == nil)
            #expect(Preferences.globalShortcutOff)
            #expect(ShortcutText.menuLine(.off) == nil)
            // 다음 실행도 꺼진 채로.
            let next = GlobalShortcut(registrar: FakeRegistrar(), systemShortcuts: { [] })
            #expect(!next.enabled)
            shortcut.setEnabled(true)
            #expect(shortcut.status == .registered(real[0], skipped: []))
        }
    }

    @Test("다시 확인: 다른 앱이 놓은 뒤 첫 후보로 돌아감")
    func retry() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            fake.occupied = ["hyper-return"]
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            shortcut.activate()
            #expect(shortcut.registeredCombo == real[1])
            fake.occupied = []
            shortcut.retry()
            #expect(shortcut.status == .registered(real[0], skipped: []))
            #expect(fake.calls.suffix(3) == ["unregister hyper-m", "try hyper-return", "register hyper-return"])
        }
    }

    @Test("저장된 조합 이름이 후보에 없으면 자동")
    func unknownSavedChoice() async {
        await withVolatilePreferences(["globalShortcutChoice": "hyper-zzz"]) {
            let shortcut = GlobalShortcut(registrar: FakeRegistrar(), systemShortcuts: { [] })
            #expect(shortcut.choice == .automatic)
        }
    }

    @Test("물리적으로 한 번 누르면 한 번: 누른 채 반복은 무시, 놓은 뒤 다시 누르면 다시 반응")
    func oncePerPress() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            var presses = 0
            shortcut.onPress = { presses += 1 }
            shortcut.activate()
            fake.press()
            #expect(shortcut.handle(.pressed) == .repeatIgnored)
            fake.press()
            #expect(presses == 1)
            fake.release()
            fake.press()
            #expect(presses == 2)
            fake.release()
        }
    }

    @Test("바꾸는 중 놓기를 못 받아도 다음 누름이 막히지 않음 (등록을 바꾸면 누름 상태를 지움)")
    func changeResetsHeldState() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            var presses = 0
            shortcut.onPress = { presses += 1 }
            shortcut.activate()
            fake.press()
            shortcut.setChoice(.fixed("hyper-m"))
            fake.press()
            #expect(presses == 2)
        }
    }

    @Test("꺼져 있거나 종료한 뒤의 누름에는 반응하지 않음, 종료 때 해제")
    func noPressWhenOffOrShutDown() async {
        await withVolatilePreferences {
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            var presses = 0
            shortcut.onPress = { presses += 1 }
            shortcut.activate()
            shortcut.setEnabled(false)
            fake.press(); fake.release()
            shortcut.setEnabled(true)
            shortcut.shutdown()
            #expect(fake.current == nil)
            #expect(fake.calls.last == "unregister hyper-return")
            fake.press(); fake.release()
            #expect(presses == 0)
            // 종료 뒤에는 설정을 바꿔도 다시 등록하지 않음.
            shortcut.retry()
            #expect(fake.current == nil)
        }
    }

    @Test("화면 문구: 등록된 조합만 도움말·VoiceOver 힌트에 들어감")
    func texts() {
        let registered = GlobalShortcut.Status.registered(real[0], skipped: [])
        #expect(ShortcutText.help(registered) == "연속 통역 시작/정지 (⌘↩ · 다른 앱에서도 ⌃⌥⇧⌘↩)")
        #expect(ShortcutText.accessibilityHint(registered)
            == "단축키 Command-Return. 다른 앱에서도 Control-Option-Shift-Command-Return")
        #expect(ShortcutText.status(registered) == "⌃⌥⇧⌘↩ 사용 중")
        #expect(ShortcutText.help(.off) == "연속 통역 시작/정지 (⌘↩)")
        #expect(ShortcutText.accessibilityHint(.pending) == "단축키 Command-Return")
        #expect(ShortcutText.menuLine(.pending) == nil)
        #expect(ShortcutText.skips([.init(combo: real[0], reason: .macOSShortcut)]) == "⌃⌥⇧⌘↩ macOS 키보드 단축키에서 사용 중")
    }
}

@MainActor
@Suite("전역 단축키와 세션", .serialized)
struct ShortcutSessionTests {
    @Test("누름 동작: 대기 → 시작, 통역 중 → 정지, 시작 중·정지 중·앞 누름 처리 중에는 무시")
    func decision() {
        #expect(AppModel.shortcutAction(phase: .idle, busy: false) == .start)
        #expect(AppModel.shortcutAction(phase: .running, busy: false) == .stop)
        #expect(AppModel.shortcutAction(phase: .starting, busy: false) == .ignoredTransition)
        #expect(AppModel.shortcutAction(phase: .stopping, busy: false) == .ignoredTransition)
        for phase in [InterpreterSession.Phase.idle, .running, .starting, .stopping] {
            #expect(AppModel.shortcutAction(phase: phase, busy: true) == .ignoredPending)
        }
    }

    @Test("격리 데모는 전역 단축키를 등록하지 않음 (activate 해도 그대로)")
    func demoDoesNotRegister() async {
        let options = LaunchOptions.parse(["Maru", "--ui-demo"])
        await withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.shortcut.status == .notInThisProcess)
            model.shortcut.activate()
            #expect(model.shortcut.status == .notInThisProcess)
            #expect(ShortcutText.menuLine(model.shortcut.status) == "격리 데모: 전역 단축키 없음")
        }
    }

    @Test("--demo-hotkey-test 는 검사 전용 조합만 후보로 씀 (activate 전에는 등록하지 않음)")
    func hotKeyTestDemoUsesTestCandidates() async {
        let options = LaunchOptions.parse(["Maru", "--ui-demo", "--demo-hotkey-test"])
        await withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.shortcut.candidates == ShortcutCatalog.testCandidates)
            #expect(model.shortcut.status == .pending)
        }
    }

    @Test("--demo-hotkey-test 는 --ui-demo 와 함께일 때만, 기본은 꺼짐")
    func launchFlag() {
        #expect(LaunchOptions.parse(["Maru", "--demo-hotkey-test"]).demo == nil)
        #expect(LaunchOptions.parse(["Maru", "--ui-demo"]).demo?.hotKeyTest == false)
        #expect(LaunchOptions.parse(["Maru", "--ui-demo", "--demo-hotkey-test"]).demo?.hotKeyTest == true)
    }

    @Test("합성 세션: 단축키 누름 → 시작, 누른 채 반복·처리 중 누름은 무시, 다시 누름 → 정지")
    func pressTogglesDemoSession() async throws {
        let options = LaunchOptions.parse(["Maru", "--ui-demo", "--demo-empty"])
        try await withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            let fake = FakeRegistrar()
            let shortcut = GlobalShortcut(registrar: fake, systemShortcuts: { [] })
            var actions: [AppModel.ShortcutAction] = []
            shortcut.onPress = { actions.append(model.toggleFromShortcut()) }
            shortcut.activate()

            fake.press()
            fake.press() // 누른 채 반복: 무시 (세션에 닿지 않음)
            #expect(actions == [.start])
            #expect(model.toggleFromShortcut() == .ignoredPending) // 앞 누름 처리 중
            try await waitUntil { model.session.phase == .running && !model.shortcutBusy }
            fake.release()

            fake.press()
            fake.release()
            #expect(actions == [.start, .stop])
            try await waitUntil { model.session.phase == .idle && !model.shortcutBusy }

            // 앱 안 ⌘↩ 경로(model.toggle)도 같은 세션을 그대로 시작/정지.
            model.toggle()
            try await waitUntil { model.session.phase == .running }
            fake.press(); fake.release()
            #expect(actions.last == .stop)
            try await waitUntil { model.session.phase == .idle && !model.shortcutBusy }
        }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("시간 초과")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
