import AppKit
import Carbon.HIToolbox
import Foundation
@testable import Maju
import MajuCore
import Testing

// 전역 단축키 (기본 ⌃⇧↩). 실제 Carbon 등록은 하지 않습니다: 가짜 등록 창구와 메모리 저장소만 씁니다.

/// 가짜 등록 창구: Carbon 을 부르지 않고 등록·해제 순서와 다른 앱 점유를 흉내 냅니다.
@MainActor
private final class FakeRegistrar: HotKeyRegistrar {
    var onEvent: ((UInt32, HotKeyEvent) -> Void)?
    /// 다른 앱이 독점 등록해 둔 조합.
    var occupied: Set<HotKeyCombo> = []
    var failing: [HotKeyCombo: Int32] = [:]
    private(set) var active: [UInt32: HotKeyCombo] = [:]
    private(set) var calls: [String] = []
    private var next: UInt32 = 0

    func register(_ combo: HotKeyCombo) -> HotKeyRegistration {
        calls.append("try \(name(combo))")
        if occupied.contains(combo) { return .occupied }
        if let code = failing[combo] { return .failed(code) }
        next += 1
        active[next] = combo
        calls.append("register \(name(combo))")
        return .registered(next)
    }

    func unregister(_ id: UInt32) {
        if let combo = active.removeValue(forKey: id) { calls.append("unregister \(name(combo))") }
    }

    var registered: [HotKeyCombo] { active.sorted { $0.key < $1.key }.map(\.value) }
    func id(of combo: HotKeyCombo) -> UInt32? { active.first { $0.value == combo }?.key }
    func press(_ combo: HotKeyCombo) { if let id = id(of: combo) { onEvent?(id, .pressed) } }
    func release(_ combo: HotKeyCombo) { if let id = id(of: combo) { onEvent?(id, .released) } }
    func send(id: UInt32, _ event: HotKeyEvent) { onEvent?(id, event) }
}

/// 자판과 상관없는 이름 (미국 배열 표).
private func name(_ combo: HotKeyCombo) -> String { combo.symbols(layout: { _ in nil }) }

private let ctrl = HotKeyCombo.control, opt = HotKeyCombo.option, shift = HotKeyCombo.shift, cmd = HotKeyCombo.command
private let dflt = HotKeyCombo.defaultToggle
private let ctrlOptJ = HotKeyCombo(keyCode: UInt32(kVK_ANSI_J), modifiers: ctrl | opt)
private let ctrlOptM = HotKeyCombo(keyCode: UInt32(kVK_ANSI_M), modifiers: ctrl | opt)
private func combo(_ key: Int, _ mods: UInt32) -> HotKeyCombo { HotKeyCombo(keyCode: UInt32(key), modifiers: mods) }

@MainActor
private func makeShortcut(_ fake: FakeRegistrar, store: PreferenceStore = .volatile(),
                          configuration: GlobalShortcut.Configuration = .app,
                          system: [SystemShortcuts.Entry] = [],
                          clock: @escaping () -> ContinuousClock.Instant = { .now }) -> GlobalShortcut {
    GlobalShortcut(registrar: fake, configuration: configuration, store: store, systemShortcuts: { system }, clock: clock)
}

@Suite("전역 단축키 조합·규칙·표기")
struct ShortcutKeyTests {
    @Test("기본은 ⌃⇧↩ (Control-Shift-Return): 마주 안 ⌘↩ 와 다르고 규칙을 통과")
    func defaultCombo() {
        #expect(dflt.keyCode == UInt32(kVK_Return))
        #expect(dflt.modifiers == ctrl | shift)
        #expect(name(dflt) == "⌃⇧↩")
        #expect(dflt.spoken(layout: { _ in nil }) == "Control-Shift-Return")
        #expect(ShortcutPolicy.problem(dflt) == nil)
        #expect(dflt != combo(kVK_Return, cmd))
        #expect(dflt != combo(kVK_Return, ctrl | opt | shift | cmd)) // 이전 빌드의 네 수정 키 조합이 아님
    }

    @Test("규칙: 맨 키·⇧ 글자·⌥ 글자·수정 키 하나는 거절 (글자 입력·다른 앱 명령 보호)")
    func protectsTyping() {
        for c in [combo(kVK_Return, 0), combo(kVK_ANSI_A, 0), combo(kVK_ANSI_A, shift), combo(kVK_Return, shift),
                  combo(kVK_ANSI_A, opt | shift), combo(kVK_ANSI_S, cmd), combo(kVK_ANSI_C, ctrl), combo(kVK_Space, opt),
                  combo(kVK_F18, shift)] {
            #expect(ShortcutPolicy.problem(c) == .needsModifiers, "\(name(c))")
        }
    }

    @Test("규칙: 마주 안 단축키(⌘↩ 등)와 흔한 macOS 표준 단축키는 이름과 함께 거절")
    func protectsInApp() {
        #expect(ShortcutPolicy.problem(combo(kVK_Return, cmd)) == .majuShortcut("통역 시작/정지 ⌘↩"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_1, cmd)) == .majuShortcut("방향 자동 감지 ⌘1"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_K, ctrl | shift)) == nil)
        #expect(ShortcutPolicy.problem(combo(kVK_Delete, shift | cmd)) == .majuShortcut("자막 지우기 ⇧⌘⌫"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_Equal, shift | cmd)) == .majuShortcut("자막 글자 크게 ⌘+"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_Equal, opt | shift | cmd)) == .majuShortcut("자막 창 글자 크게 ⌥⌘+"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_Minus, opt | cmd)) == .majuShortcut("자막 창 글자 작게 ⌥⌘−"))
        #expect(ShortcutPolicy.problem(combo(kVK_DownArrow, cmd)) == .majuShortcut("최신 자막으로 ⌘↓"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_Z, shift | cmd)) == .standardShortcut("다시 실행 ⇧⌘Z"))
        #expect(ShortcutPolicy.problem(combo(kVK_ANSI_F, ctrl | cmd)) == .standardShortcut("전체 화면 ⌃⌘F"))
        #expect(ShortcutPolicy.problem(combo(kVK_Escape, opt | cmd)) == .standardShortcut("강제 종료 ⌥⌘⎋"))
    }

    @Test("규칙: ⌃ 또는 ⌘ 를 포함한 수정 키 두 개 이상이면 받음")
    func accepts() {
        for c in [dflt, ctrlOptJ, ctrlOptM, combo(kVK_Return, shift | cmd), combo(kVK_F18, ctrl | shift),
                  combo(kVK_Return, ctrl | opt | shift | cmd), combo(kVK_ANSI_K, ctrl | cmd)] {
            #expect(ShortcutPolicy.problem(c) == nil, "\(name(c))")
        }
    }

    @Test("검사용 데모 조합(F16–F19)은 실제 기본 ⌃⇧↩ 와 키가 겹치지 않음")
    func testKeysDisjoint() {
        let test = GlobalShortcut.Configuration.hotKeyTest
        #expect(name(test.defaultCombo) == "⌃⇧F18")
        #expect(test.allowedKeys?.contains(test.defaultCombo.keyCode) == true)
        #expect(test.allowedKeys?.contains(dflt.keyCode) == false)
        #expect(GlobalShortcut.Configuration.app.allowedKeys == nil)
        #expect(GlobalShortcut.Configuration.app.defaultCombo == dflt)
        #expect(GlobalShortcut.testStoreName != "app.maju.Maju")
    }

    @Test("macOS 단축키 비교: 켜진 것만, 같은 키·같은 ⌃⌥⇧⌘. fn 은 기능 키·방향 키에서만 무시")
    func systemConflicts() {
        typealias E = SystemShortcuts.Entry
        let fn = SystemShortcuts.fnBit
        // 실측: 이 Mac 에 켜져 있는 ⌃↩(문맥 메뉴 보기)는 ⌃⇧↩ 와 겹치지 않음.
        #expect(!SystemShortcuts.conflicts(dflt, in: [E(keyCode: UInt32(kVK_Return), modifiers: ctrl, enabled: true)]))
        #expect(SystemShortcuts.conflicts(dflt, in: [E(keyCode: UInt32(kVK_Return), modifiers: ctrl | shift, enabled: true)]))
        #expect(!SystemShortcuts.conflicts(dflt, in: [E(keyCode: UInt32(kVK_Return), modifiers: ctrl | shift, enabled: false)]))
        // 글자 키·Return 의 fn(지구본) 단축키는 fn 없는 조합과 다름.
        #expect(!SystemShortcuts.conflicts(dflt, in: [E(keyCode: UInt32(kVK_Return), modifiers: ctrl | shift | fn, enabled: true)]))
        // 방향 키·기능 키는 키보드가 fn 을 붙여 보내므로 같은 조합.
        let left = combo(kVK_LeftArrow, ctrl | opt)
        #expect(SystemShortcuts.conflicts(left, in: [E(keyCode: UInt32(kVK_LeftArrow), modifiers: ctrl | opt | fn, enabled: true)]))
        let f18 = combo(kVK_F18, ctrl | shift)
        #expect(SystemShortcuts.conflicts(f18, in: [E(keyCode: UInt32(kVK_F18), modifiers: ctrl | shift | fn, enabled: true)]))
    }

    @Test("이 Mac 의 실제 macOS 단축키 목록을 읽을 수 있음 (읽기만, 등록 없음)")
    func readsSystemShortcuts() {
        #expect(!SystemShortcuts.current().isEmpty)
    }

    @Test("누름 경계: 놓기 전 다시 오는 누름은 무시, 놓으면 다시 반응, 놓기를 잃어도 2초 뒤에는 새 누름")
    func pressEdge() {
        var edge = PressEdge()
        let t0 = ContinuousClock.now
        var results: [Bool] = []
        results.append(edge.pressed(at: t0))
        results.append(edge.pressed(at: t0 + .milliseconds(40)))
        results.append(edge.pressed(at: t0 + .milliseconds(1500)))
        edge.released()
        results.append(edge.pressed(at: t0 + .milliseconds(1600)))
        // 놓기 이벤트 없이 오래 지난 누름 (보안 입력 중 놓음 등): 막히지 않음.
        results.append(edge.pressed(at: t0 + .seconds(5)))
        #expect(results == [true, false, false, true, true])
    }

    @Test("표기: 글자 키는 주어진 자판 글자, 특수 키는 Apple 기호, 자판을 읽지 못하면 미국 배열")
    func labels() {
        let azertyQ = combo(kVK_ANSI_Q, ctrl | shift) // 프랑스어 자판에서 이 자리는 A
        #expect(azertyQ.symbols(layout: { $0 == UInt32(kVK_ANSI_Q) ? "a" : nil }) == "⌃⇧A")
        #expect(azertyQ.symbols(layout: { _ in nil }) == "⌃⇧Q")
        #expect(combo(kVK_F18, ctrl | shift).symbols(layout: { _ in "x" }) == "⌃⇧F18")
        #expect(combo(kVK_Space, ctrl | cmd).symbols(layout: { _ in nil }) == "⌃⌘Space")
        #expect(combo(kVK_ANSI_Keypad1, ctrl | opt).symbols(layout: { _ in nil }) == "⌃⌥Keypad 1")
        #expect(ctrlOptJ.spoken(layout: { _ in "j" }) == "Control-Option-J")
        #expect(combo(kVK_UpArrow, ctrl | opt | shift | cmd).spoken(layout: { _ in nil }) == "Control-Option-Shift-Command-Up Arrow")
        #expect(HotKeyCombo.modifierSymbols(cmd | ctrl | shift | opt) == "⌃⌥⇧⌘")
    }

    @Test("저장 형식: JSON 으로 왕복, 읽을 때도 ⌃⌥⇧⌘ 밖의 비트는 버림")
    func codable() throws {
        let data = try JSONEncoder().encode(ctrlOptJ)
        #expect(try JSONDecoder().decode(HotKeyCombo.self, from: data) == ctrlOptJ)
        let bits = ctrl | opt | 0x20000 | 0x400
        let raw = Data(#"{"keyCode":38,"modifiers":\#(bits)}"#.utf8)
        #expect(try JSONDecoder().decode(HotKeyCombo.self, from: raw) == ctrlOptJ)
    }
}

@MainActor
@Suite("자판 배열 표기 (이 Mac 의 실제 자판 자료, 자판은 바꾸지 않음)")
struct KeyboardLayoutTests {
    @Test("단축키 글자는 지금 ASCII 자판 기준: 한글·아랍어 입력 중이어도 라틴 글자")
    func asciiLayout() throws {
        let j = try #require(KeyboardLayout.asciiCharacter(for: UInt32(kVK_ANSI_J)))
        let ascii = j.unicodeScalars.allSatisfy { $0.isASCII }
        #expect(ascii, "\(j)")
        #expect(KeyboardLayout.asciiLayoutID != nil)
        #expect(ctrlOptJ.symbols.hasPrefix("⌃⌥"))
        #expect(dflt.symbols == "⌃⇧↩")
    }

    @Test("설치된 자판으로 바꿔 본 글자: 프랑스어 Q 자리 = A, 독일어 Z 자리 = Y, 한글 2벌식 J 자리 = ㅓ (그래서 ASCII 자판을 씀)")
    func installedLayouts() {
        if let fr = KeyboardLayout.character(for: UInt32(kVK_ANSI_Q), layoutID: "com.apple.keylayout.French") {
            #expect(fr == "a")
            #expect(combo(kVK_ANSI_Q, ctrl | shift).symbols(layout: { KeyboardLayout.character(for: $0, layoutID: "com.apple.keylayout.French") }) == "⌃⇧A")
        }
        if let de = KeyboardLayout.character(for: UInt32(kVK_ANSI_Z), layoutID: "com.apple.keylayout.German") {
            #expect(de == "y")
        }
        if let ko = KeyboardLayout.character(for: UInt32(kVK_ANSI_J), layoutID: "com.apple.keylayout.2SetHangul") {
            #expect(ko == "ㅓ")
        }
        if let abc = KeyboardLayout.character(for: UInt32(kVK_ANSI_J), layoutID: "com.apple.keylayout.ABC") {
            #expect(abc == "j")
        }
    }
}

@MainActor
@Suite("전역 단축키 등록·바꾸기·저장", .serialized)
struct GlobalShortcutTests {
    @Test("만들기만 해서는 아무것도 등록하지 않음 (앱 시작 때 activate 해야 등록)")
    func noRegistrationBeforeActivate() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        #expect(shortcut.status == .pending)
        #expect(fake.calls.isEmpty)
        #expect(!shortcut.canEdit)
    }

    @Test("처음 실행: 저장된 것이 없으면 ⌃⇧↩ 를 켜진 채 등록, 기본값은 저장소에 쓰지 않음")
    func firstLaunchDefault() {
        let fake = FakeRegistrar()
        let store = PreferenceStore.volatile()
        let shortcut = makeShortcut(fake, store: store)
        shortcut.activate()
        #expect(shortcut.enabled)
        #expect(shortcut.status == .registered(dflt))
        #expect(fake.registered == [dflt])
        #expect(fake.calls == ["try ⌃⇧↩", "register ⌃⇧↩"])
        #expect(store.data(forKey: GlobalShortcut.Keys.combo) == nil)
        #expect(!store.bool(forKey: GlobalShortcut.Keys.off))
    }

    @Test("이전 빌드의 네 수정 키 설정(globalShortcutOff·globalShortcutChoice)은 새 기본값을 덮지 않음")
    func legacyPreferencesIgnored() {
        let fake = FakeRegistrar()
        let store = PreferenceStore.volatile(["globalShortcutOff": true, "globalShortcutChoice": "hyper-m"])
        let shortcut = makeShortcut(fake, store: store)
        #expect(shortcut.enabled)
        #expect(shortcut.combo == dflt)
        shortcut.activate()
        #expect(shortcut.status == .registered(dflt))
        #expect(GlobalShortcut.Keys.legacy.allSatisfy { $0 != GlobalShortcut.Keys.combo && $0 != GlobalShortcut.Keys.off })
    }

    @Test("저장된 값이 깨졌거나 규칙에 맞지 않으면 기본 ⌃⇧↩")
    func corruptSavedCombo() throws {
        let bare = try JSONEncoder().encode(combo(kVK_ANSI_A, 0))
        for value: Any in [Data("not json".utf8), bare, "⌃⇧J"] {
            let shortcut = makeShortcut(FakeRegistrar(), store: .volatile([GlobalShortcut.Keys.combo: value]))
            #expect(shortcut.combo == dflt)
        }
    }

    @Test("다른 앱이 ⌃⇧↩ 를 독점 등록했으면 '등록하지 못함'과 이유. 다른 조합으로 몰래 바꾸지 않음")
    func defaultOccupiedNoSubstitute() {
        let fake = FakeRegistrar()
        fake.occupied = [dflt]
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        #expect(shortcut.status == .unavailable(dflt, .otherApp))
        #expect(fake.registered.isEmpty)
        #expect(fake.calls == ["try ⌃⇧↩"])
        #expect(shortcut.canRetry)
        #expect(ShortcutText.menuLine(shortcut.status) == "전역 단축키 ⌃⇧↩ 등록하지 못함")
        #expect(ShortcutText.status(shortcut.status) == "⌃⇧↩ 등록하지 못함: 다른 앱이 이미 독점 등록함")
        #expect(ShortcutText.help(shortcut.status) == "연속 통역 시작/정지 (⌘↩)")
        // 다른 앱이 놓은 뒤 다시 확인.
        fake.occupied = []
        shortcut.retry()
        #expect(shortcut.status == .registered(dflt))
    }

    @Test("macOS 키보드 단축키에 켜져 있으면 등록을 시도조차 하지 않음")
    func systemConflictNotAttempted() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake, system: [.init(keyCode: UInt32(kVK_Return), modifiers: ctrl | shift, enabled: true)])
        shortcut.activate()
        #expect(shortcut.status == .unavailable(dflt, .macOSShortcut))
        #expect(fake.calls.isEmpty)
    }

    @Test("바꾸기: 새 조합을 먼저 등록하고 성공한 뒤 이전 조합을 해제, 저장")
    func changeRegistersBeforeReleasing() throws {
        let fake = FakeRegistrar()
        let store = PreferenceStore.volatile()
        let shortcut = makeShortcut(fake, store: store)
        shortcut.activate()
        let result = shortcut.change(to: ctrlOptJ)
        #expect(result == .changed(from: dflt, to: ctrlOptJ))
        #expect(fake.calls == ["try ⌃⇧↩", "register ⌃⇧↩", "try ⌃⌥J", "register ⌃⌥J", "unregister ⌃⇧↩"])
        #expect(fake.registered == [ctrlOptJ])
        #expect(shortcut.status == .registered(ctrlOptJ))
        let saved = try #require(store.data(forKey: GlobalShortcut.Keys.combo))
        #expect(try JSONDecoder().decode(HotKeyCombo.self, from: saved) == ctrlOptJ)
        #expect(ShortcutText.edit(result) == "바꿈: ⌃⇧↩ → \(ctrlOptJ.symbols)")
    }

    @Test("바꾸기 실패(다른 앱 점유): 쓰던 ⌃⇧↩ 는 그대로 등록·동작, 저장값도 그대로")
    func failedEditKeepsWorkingBinding() {
        let fake = FakeRegistrar()
        fake.occupied = [ctrlOptJ]
        let store = PreferenceStore.volatile()
        let shortcut = makeShortcut(fake, store: store)
        var presses = 0
        shortcut.onPress = { presses += 1 }
        shortcut.activate()
        let result = shortcut.change(to: ctrlOptJ)
        #expect(result == .rejected(ctrlOptJ, .otherApp, kept: dflt))
        #expect(shortcut.status == .registered(dflt))
        #expect(shortcut.combo == dflt)
        #expect(fake.registered == [dflt])
        #expect(!fake.calls.contains("unregister ⌃⇧↩"))
        #expect(store.data(forKey: GlobalShortcut.Keys.combo) == nil)
        #expect(shortcut.lastEdit == result)
        fake.press(dflt); fake.release(dflt)
        #expect(presses == 1)
    }

    @Test("바꾸기 실패(macOS 단축키·규칙): 등록 시도 없이 거절, 쓰던 조합 유지")
    func rejectedWithoutTouchingRegistrar() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake, system: [.init(keyCode: UInt32(kVK_ANSI_M), modifiers: ctrl | opt, enabled: true)])
        shortcut.activate()
        let before = fake.calls
        #expect(shortcut.change(to: ctrlOptM) == .rejected(ctrlOptM, .macOSShortcut, kept: dflt))
        #expect(shortcut.change(to: combo(kVK_Return, cmd)) == .rejected(combo(kVK_Return, cmd), .majuShortcut("통역 시작/정지 ⌘↩"), kept: dflt))
        #expect(shortcut.change(to: combo(kVK_ANSI_A, shift)) == .rejected(combo(kVK_ANSI_A, shift), .needsModifiers, kept: dflt))
        #expect(fake.calls == before)
        #expect(shortcut.status == .registered(dflt))
    }

    @Test("같은 조합으로 바꾸기는 그대로 (해제·재등록 없음)")
    func sameComboUnchanged() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        #expect(shortcut.change(to: dflt) == .unchanged(dflt))
        #expect(fake.calls == ["try ⌃⇧↩", "register ⌃⇧↩"])
    }

    @Test("다시 실행: 바꾼 조합을 읽어 그 조합만 등록 (기본값으로 되돌리지 않음)")
    func persistsAcrossRestart() {
        let store = PreferenceStore.volatile()
        let first = makeShortcut(FakeRegistrar(), store: store)
        first.activate()
        first.change(to: ctrlOptJ)
        first.shutdown()
        let fake = FakeRegistrar()
        let next = makeShortcut(fake, store: store)
        #expect(next.combo == ctrlOptJ)
        next.activate()
        #expect(next.status == .registered(ctrlOptJ))
        #expect(fake.calls == ["try ⌃⌥J", "register ⌃⌥J"])
    }

    @Test("저장된 조합을 다음 실행 때 쓸 수 없으면 그 조합으로 '등록하지 못함' (기본값으로 몰래 바꾸지 않음)")
    func savedComboUnavailableAtLaunch() throws {
        let store = PreferenceStore.volatile([GlobalShortcut.Keys.combo: try JSONEncoder().encode(ctrlOptJ)])
        let fake = FakeRegistrar()
        fake.occupied = [ctrlOptJ]
        let shortcut = makeShortcut(fake, store: store)
        shortcut.activate()
        #expect(shortcut.status == .unavailable(ctrlOptJ, .otherApp))
        #expect(!fake.calls.contains("try ⌃⇧↩"))
        #expect(store.data(forKey: GlobalShortcut.Keys.combo) != nil)
    }

    @Test("기본값으로: 성공하면 ⌃⇧↩ 등록·저장값 지움, 기본값을 쓸 수 없으면 지금 조합 유지")
    func resetToDefault() {
        let fake = FakeRegistrar()
        let store = PreferenceStore.volatile()
        let shortcut = makeShortcut(fake, store: store)
        shortcut.activate()
        shortcut.change(to: ctrlOptJ)
        fake.occupied = [dflt]
        #expect(shortcut.resetToDefault() == .rejected(dflt, .otherApp, kept: ctrlOptJ))
        #expect(fake.registered == [ctrlOptJ])
        #expect(shortcut.status == .registered(ctrlOptJ))
        fake.occupied = []
        #expect(shortcut.resetToDefault() == .changed(from: ctrlOptJ, to: dflt))
        #expect(fake.registered == [dflt])
        #expect(store.data(forKey: GlobalShortcut.Keys.combo) == nil)
        #expect(shortcut.isDefault)
    }

    @Test("끄기: 해제하고 저장, 다음 실행도 꺼짐, 다시 켜면 저장된 조합 등록")
    func offPersists() {
        let store = PreferenceStore.volatile()
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake, store: store)
        shortcut.activate()
        shortcut.change(to: ctrlOptJ)
        shortcut.setEnabled(false)
        #expect(shortcut.status == .off)
        #expect(fake.registered.isEmpty)
        #expect(store.bool(forKey: GlobalShortcut.Keys.off))
        #expect(!shortcut.canEdit)
        #expect(shortcut.change(to: ctrlOptM) == .rejected(ctrlOptM, .notActive, kept: nil))
        #expect(ShortcutText.menuLine(.off) == nil)
        shortcut.shutdown()

        let fake2 = FakeRegistrar()
        let next = makeShortcut(fake2, store: store)
        next.activate()
        #expect(!next.enabled)
        #expect(next.status == .off)
        #expect(fake2.calls.isEmpty)
        next.setEnabled(true)
        #expect(next.status == .registered(ctrlOptJ))
        #expect(store.bool(forKey: GlobalShortcut.Keys.off) == false)
    }

    @Test("물리적으로 한 번 누르면 한 번: 누른 채 반복은 무시, 놓은 뒤 다시 누르면 다시 반응")
    func oncePerPress() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        var presses = 0
        shortcut.onPress = { presses += 1 }
        shortcut.activate()
        fake.press(dflt)
        #expect(shortcut.handle(.pressed, id: fake.id(of: dflt)!) == .repeatIgnored)
        fake.press(dflt)
        #expect(presses == 1)
        fake.release(dflt)
        fake.press(dflt)
        #expect(presses == 2)
    }

    @Test("놓기 이벤트를 잃어도 다음 누름이 영영 막히지 않음 (2초 뒤 새 누름)")
    func lostReleaseRecovers() {
        let fake = FakeRegistrar()
        var now = ContinuousClock.now
        let shortcut = makeShortcut(fake, clock: { now })
        var presses = 0
        shortcut.onPress = { presses += 1 }
        shortcut.activate()
        fake.press(dflt)
        now += .seconds(3)
        fake.press(dflt)
        #expect(presses == 2)
    }

    @Test("바꾼 뒤 이전 조합의 늦은 이벤트는 무시")
    func staleEventsIgnored() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        var presses = 0
        shortcut.onPress = { presses += 1 }
        shortcut.activate()
        let oldID = fake.id(of: dflt)!
        shortcut.change(to: ctrlOptJ)
        #expect(shortcut.handle(.pressed, id: oldID) == nil)
        fake.send(id: oldID, .pressed)
        #expect(presses == 0)
        fake.press(ctrlOptJ)
        #expect(presses == 1)
    }

    @Test("기록 중에 지금 단축키를 누르면 통역을 건드리지 않고 '그대로'로 기록을 끝냄")
    func recordingDoesNotToggle() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        var presses = 0
        shortcut.onPress = { presses += 1 }
        shortcut.activate()
        shortcut.beginRecording()
        #expect(shortcut.isRecording)
        #expect(shortcut.handle(.pressed, id: fake.id(of: dflt)!) == .recordedCurrent)
        #expect(presses == 0)
        #expect(!shortcut.isRecording)
        #expect(shortcut.lastEdit == .unchanged(dflt))
        fake.release(dflt)
        fake.press(dflt)
        #expect(presses == 1)
    }

    @Test("기록: 수정 키만 → 기다림, 규칙 위반 → 이유를 보여 주고 계속 기록, esc → 취소(쓰던 조합 유지)")
    func recorderSteps() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        shortcut.beginRecording()
        shortcut.recorderModifiersChanged(ctrl | shift | 0x20000)
        #expect(shortcut.recording?.heldModifiers == ctrl | shift)
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Shift), modifiers: shift) == .waiting)
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_ANSI_S), modifiers: cmd) == .rejected(.needsModifiers))
        #expect(shortcut.isRecording)
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Return), modifiers: cmd) == .rejected(.majuShortcut("통역 시작/정지 ⌘↩")))
        #expect(shortcut.recording?.rejection == .init(combo: combo(kVK_Return, cmd), problem: .majuShortcut("통역 시작/정지 ⌘↩")))
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Escape), modifiers: 0) == .cancelled)
        #expect(!shortcut.isRecording)
        #expect(shortcut.lastEdit == .cancelled(kept: dflt))
        #expect(fake.registered == [dflt])
        #expect(ShortcutText.edit(.cancelled(kept: dflt)) == "기록 취소. ⌃⇧↩ 계속 사용 중")
    }

    @Test("기록: 쓸 수 있는 조합을 누르면 바꾸고 끝냄. 점유된 조합이면 이유를 보여 주고 계속 기록, 쓰던 조합 유지")
    func recorderChange() {
        let fake = FakeRegistrar()
        fake.occupied = [ctrlOptM]
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        shortcut.beginRecording()
        #expect(shortcut.recorderKeyDown(keyCode: ctrlOptM.keyCode, modifiers: ctrlOptM.modifiers) == .rejected(.otherApp))
        #expect(shortcut.isRecording)
        #expect(fake.registered == [dflt])
        #expect(shortcut.recorderKeyDown(keyCode: ctrlOptJ.keyCode, modifiers: ctrlOptJ.modifiers | 0x400) == .changed(ctrlOptJ))
        #expect(!shortcut.isRecording)
        #expect(fake.registered == [ctrlOptJ])
        #expect(shortcut.lastEdit == .changed(from: dflt, to: ctrlOptJ))
        // 기록한 키를 누른 채 있으면 새 조합으로 오는 반복은 통역을 바꾸지 않음. 놓은 뒤에는 반응.
        var presses = 0
        shortcut.onPress = { presses += 1 }
        fake.press(ctrlOptJ)
        #expect(presses == 0)
        fake.release(ctrlOptJ)
        fake.press(ctrlOptJ)
        #expect(presses == 1)
        // 기록하지 않을 때 받은 키는 무시.
        #expect(shortcut.recorderKeyDown(keyCode: ctrlOptM.keyCode, modifiers: ctrlOptM.modifiers) == .waiting)
    }

    @Test("기록 중 끄기·기본값·종료는 기록을 취소")
    func recordingCancelledByOtherActions() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        shortcut.beginRecording()
        shortcut.setEnabled(false)
        #expect(!shortcut.isRecording)
        shortcut.beginRecording()
        #expect(!shortcut.isRecording) // 꺼져 있으면 기록하지 않음
        shortcut.setEnabled(true)
        shortcut.beginRecording()
        shortcut.shutdown()
        #expect(!shortcut.isRecording)
    }

    @Test("종료: 해제하고, 그 뒤의 누름·다시 확인에는 반응하지 않음")
    func shutdown() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        var presses = 0
        shortcut.onPress = { presses += 1 }
        shortcut.activate()
        let id = fake.id(of: dflt)!
        shortcut.shutdown()
        #expect(fake.registered.isEmpty)
        #expect(fake.calls.last == "unregister ⌃⇧↩")
        fake.send(id: id, .pressed)
        #expect(presses == 0)
        shortcut.retry()
        #expect(fake.registered.isEmpty)
        #expect(shortcut.status == .pending)
    }

    @Test("검사용 데모 설정: 기본 ⌃⇧F18, F16–F19 밖의 키(실제 ⌃⇧↩ 포함)는 등록하지 않음")
    func testConfiguration() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake, configuration: .hotKeyTest)
        shortcut.activate()
        let f18 = combo(kVK_F18, ctrl | shift), f19 = combo(kVK_F19, ctrl | shift)
        #expect(shortcut.status == .registered(f18))
        #expect(shortcut.change(to: dflt) == .rejected(dflt, .testKeysOnly, kept: f18))
        #expect(!fake.calls.contains("try ⌃⇧↩"))
        #expect(shortcut.change(to: f19) == .changed(from: f18, to: f19))
        #expect(shortcut.resetToDefault() == .changed(from: f19, to: f18))
    }

    @Test("화면 문구: 실제 등록된 조합만 도움말·VoiceOver 힌트·메뉴에 들어감")
    func texts() {
        let registered = GlobalShortcut.Status.registered(dflt)
        #expect(ShortcutText.help(registered) == "연속 통역 시작/정지 (⌘↩ · 다른 앱에서도 ⌃⇧↩)")
        #expect(ShortcutText.accessibilityHint(registered) == "단축키 Command-Return. 다른 앱에서도 Control-Shift-Return")
        #expect(ShortcutText.status(registered) == "⌃⇧↩ 사용 중")
        #expect(ShortcutText.menuLine(registered) == "다른 앱에서도 ⌃⇧↩")
        #expect(ShortcutText.commandMenuItem(registered) == "다른 앱에서도: ⌃⇧↩")
        #expect(ShortcutText.commandMenuItem(.off) == "전역 단축키: 꺼짐")
        #expect(ShortcutText.help(.off) == "연속 통역 시작/정지 (⌘↩)")
        #expect(ShortcutText.accessibilityHint(.pending) == "단축키 Command-Return")
        #expect(ShortcutText.menuLine(.pending) == nil)
        #expect(ShortcutText.edit(.rejected(dflt, .otherApp, kept: ctrlOptM)).hasSuffix("계속 사용 중"))
        #expect(ShortcutText.edit(.unchanged(dflt)) == "그대로: 이미 ⌃⇧↩ 사용 중")
    }
}

@MainActor
@Suite("전역 단축키와 세션", .serialized)
struct ShortcutSessionTests {
    private func withVolatilePreferences<T>(_ seed: [String: Any], _ body: () async throws -> T) async rethrows -> T {
        let saved = Preferences.store
        Preferences.store = .volatile(seed)
        defer { Preferences.store = saved }
        return try await body()
    }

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

    @Test("격리 데모는 전역 단축키를 등록하지 않음 (activate 해도 그대로, 설정도 바꿀 수 없음)")
    func demoDoesNotRegister() async {
        let options = LaunchOptions.parse(["Maju", "--ui-demo"])
        await withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.shortcut.status == .notInThisProcess)
            model.shortcut.activate()
            #expect(model.shortcut.status == .notInThisProcess)
            #expect(!model.shortcut.canEdit)
            #expect(ShortcutText.menuLine(model.shortcut.status) == "격리 데모: 전역 단축키 없음")
        }
    }

    @Test("--demo-hotkey-test 는 검사 전용 조합·별도 저장소만 씀 (activate 전에는 등록하지 않음)")
    func hotKeyTestDemo() async {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-hotkey-test"])
        await withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            #expect(model.shortcut.configuration == .hotKeyTest)
            #expect(model.shortcut.status == .pending)
        }
        let real = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-hotkey-test", "--demo-hotkey-real-default"])
        await withVolatilePreferences(Preferences.seed(for: real.demo!)) {
            #expect(AppModel(options: real).shortcut.configuration == .hotKeyTestRealDefault)
        }
    }

    @Test("검사 인자는 --ui-demo (그리고 --demo-hotkey-test) 와 함께일 때만, 기본은 꺼짐")
    func launchFlags() {
        #expect(LaunchOptions.parse(["Maju", "--demo-hotkey-test"]).demo == nil)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo"]).demo?.hotKeyTest == false)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo", "--demo-hotkey-test"]).demo?.hotKeyTest == true)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo", "--demo-hotkey-real-default"]).demo?.hotKeyRealDefault == false)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo", "--demo-hotkey-test", "--demo-hotkey-real-default"]).demo?.hotKeyRealDefault == true)
        #expect(LaunchOptions.parse(["Maju", "--ui-demo", "--demo-settings-tab=shortcut"]).demo?.settingsTab == .shortcut)
    }

    @Test("합성 세션: 누름 → 시작, 누른 채 반복·처리 중 누름은 무시, 다시 누름 → 정지, ⌘↩ 경로도 그대로")
    func pressTogglesDemoSession() async throws {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-empty"])
        try await withVolatilePreferences(Preferences.seed(for: options.demo!)) {
            let model = AppModel(options: options)
            let fake = FakeRegistrar()
            let shortcut = makeShortcut(fake)
            var actions: [AppModel.ShortcutAction] = []
            shortcut.onPress = { actions.append(model.toggleFromShortcut()) }
            shortcut.activate()

            fake.press(dflt)
            fake.press(dflt) // 누른 채 반복: 세션에 닿지 않음
            #expect(actions == [.start])
            #expect(model.toggleFromShortcut() == .ignoredPending) // 앞 누름 처리 중
            try await waitUntil { model.session.phase == .running && !model.shortcutBusy }
            fake.release(dflt)

            // 기록 중 누름은 세션을 건드리지 않음.
            shortcut.beginRecording()
            fake.press(dflt); fake.release(dflt)
            #expect(actions == [.start])
            #expect(model.session.phase == .running)

            fake.press(dflt)
            fake.release(dflt)
            #expect(actions == [.start, .stop])
            try await waitUntil { model.session.phase == .idle && !model.shortcutBusy }

            // 앱 안 ⌘↩ 경로(model.toggle)도 같은 세션을 그대로 시작/정지.
            model.toggle()
            try await waitUntil { model.session.phase == .running }
            fake.press(dflt); fake.release(dflt)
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

// MARK: - 사전 배포 검토 뒤 보완: fn(지구본), 깨진 키 코드, ⌃↩ 선택

@Suite("fn·키 코드·⌃↩ 규칙")
struct ShortcutFollowUpKeyTests {
    @Test("⌃↩ 는 직접 고를 수 있는 유일한 두 키 조합. 기본값은 그대로 ⌃⇧↩, 다른 편집 조합은 계속 거절")
    func controlReturnAllowed() {
        #expect(ShortcutPolicy.problem(.controlReturn) == nil)
        #expect(HotKeyCombo.controlReturn == combo(kVK_Return, ctrl))
        #expect(HotKeyCombo.defaultToggle == combo(kVK_Return, ctrl | shift))
        #expect(GlobalShortcut.Configuration.app.defaultCombo == dflt)
        #expect(name(.controlReturn) == "⌃↩")
        #expect(HotKeyCombo.controlReturn.spoken(layout: { _ in nil }) == "Control-Return")
        #expect(ShortcutPolicy.problem(combo(kVK_Return, cmd)) == .majuShortcut("통역 시작/정지 ⌘↩"))
        for c in [combo(kVK_Return, shift), combo(kVK_Return, opt), combo(kVK_ANSI_KeypadEnter, ctrl),
                  combo(kVK_Delete, ctrl), combo(kVK_ANSI_A, ctrl), combo(kVK_ANSI_E, ctrl), combo(kVK_ANSI_K, ctrl),
                  combo(kVK_Tab, ctrl), combo(kVK_Space, ctrl), combo(kVK_LeftArrow, ctrl), combo(kVK_ANSI_S, cmd)] {
            #expect(ShortcutPolicy.problem(c) == .needsModifiers, "\(name(c))")
        }
        #expect(ShortcutPolicy.problem(combo(kVK_Return, ctrl | opt)) == nil)
    }

    @Test("실제 가상 키 코드(0x00–0x7E)가 아니거나 수정 키 자체이면 쓸 수 없는 키")
    func unsupportedKeyCodes() {
        for code: UInt32 in [0x7F, 128, 160, 177, 0xFFFF, 70000, UInt32.max] {
            #expect(ShortcutPolicy.problem(HotKeyCombo(keyCode: code, modifiers: ctrl | shift)) == .unsupportedKey, "\(code)")
        }
        for key in [kVK_Shift, kVK_Control, kVK_Function, kVK_CapsLock, kVK_RightCommand] {
            #expect(ShortcutPolicy.problem(combo(key, ctrl | shift)) == .unsupportedKey)
        }
        #expect(KeyNames.isSupported(UInt32(kVK_UpArrow)))
        #expect(KeyNames.isSupported(UInt32(kVK_ANSI_A)))
        #expect(!KeyNames.isSupported(0x7F))
    }

    @Test("깨진 키 코드도 그리기만 하고 멈추지 않음 (자판 글자를 묻지 않고 'Key N')")
    func displayNeverTraps() {
        var asked: [UInt32] = []
        let layout: (UInt32) -> String? = { asked.append($0); return "x" }
        let bad = HotKeyCombo(keyCode: 70000, modifiers: ctrl | shift)
        #expect(bad.symbols(layout: layout) == "⌃⇧Key 70000")
        #expect(bad.spoken(layout: layout) == "Control-Shift-Key 70000")
        #expect(HotKeyCombo(keyCode: UInt32.max, modifiers: cmd).symbols(layout: layout) == "⌘Key \(UInt32.max)")
        #expect(asked.isEmpty)
    }
}

@MainActor
@Suite("fn·키 코드·⌃↩: 등록·기록·저장", .serialized)
struct ShortcutFollowUpTests {
    @Test("실제 자판 경로: 범위 밖 키 코드는 nil, 조합 표기·상태 문구도 멈추지 않음 (이전: UInt16 변환에서 SIGTRAP)")
    func realLayoutDoesNotTrap() {
        #expect(KeyboardLayout.asciiCharacter(for: 70000) == nil)
        #expect(KeyboardLayout.asciiCharacter(for: UInt32.max) == nil)
        #expect(KeyboardLayout.asciiCharacter(for: 0x7F) == nil)
        #expect(KeyboardLayout.character(for: 70000, layoutID: "com.apple.keylayout.ABC") == nil)
        let bad = HotKeyCombo(keyCode: 70000, modifiers: ctrl | shift)
        #expect(bad.symbols == "⌃⇧Key 70000")
        #expect(ShortcutText.status(.unavailable(bad, .unsupportedKey)) == "⌃⇧Key 70000 등록하지 못함: 단축키로 쓸 수 없는 키")
    }

    @Test("저장값의 키 코드가 범위 밖·특수 키·수정 키·넘침이면 기본 ⌃⇧↩ 로 시작 (자체 점검 줄도 같음)")
    func invalidSavedKeyCodeFallsBack() throws {
        let values: [Data] = [
            Data(#"{"keyCode":70000,"modifiers":4608}"#.utf8),
            Data(#"{"keyCode":160,"modifiers":4608}"#.utf8),
            Data(#"{"keyCode":56,"modifiers":4608}"#.utf8),
            Data(#"{"keyCode":4294967296,"modifiers":4608}"#.utf8),
            Data(#"{"keyCode":-1,"modifiers":4608}"#.utf8),
        ]
        for data in values {
            let store = PreferenceStore.volatile([GlobalShortcut.Keys.combo: data])
            let fake = FakeRegistrar()
            let shortcut = makeShortcut(fake, store: store)
            #expect(shortcut.combo == dflt)
            shortcut.activate()
            #expect(shortcut.status == .registered(dflt))
            #expect(fake.calls == ["try ⌃⇧↩", "register ⌃⇧↩"])

            let saved = Preferences.store
            Preferences.store = store
            defer { Preferences.store = saved }
            #expect(SelfCheck.shortcutLine().hasPrefix("전역 단축키 (등록 검사 안 함): ⌃⇧↩ (기본) · 켜짐"))
        }
    }

    @Test("바꾸기: 쓸 수 없는 키 코드는 등록 시도 없이 거절, 쓰던 조합 유지")
    func changeRejectsUnsupportedKey() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        let before = fake.calls
        let bad = HotKeyCombo(keyCode: 70000, modifiers: ctrl | shift)
        #expect(shortcut.change(to: bad) == .rejected(bad, .unsupportedKey, kept: dflt))
        #expect(fake.calls == before)
        #expect(shortcut.status == .registered(dflt))
    }

    @Test("기록: 보통 키에 fn(지구본)을 함께 누르면 거절하고 계속 기록 (쓰던 조합·피드백 유지, 등록 시도 없음)")
    func recorderRejectsFunctionOnOrdinaryKeys() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        let before = fake.calls
        shortcut.beginRecording()
        shortcut.recorderModifiersChanged(ctrl | shift, function: true)
        #expect(shortcut.recording?.heldFunction == true)
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_ANSI_J), modifiers: ctrl | shift, function: true) == .rejected(.functionModifier))
        #expect(shortcut.isRecording)
        let rejection = shortcut.recording?.rejection
        #expect(rejection?.function == true)
        #expect(rejection?.combo == combo(kVK_ANSI_J, ctrl | shift))
        #expect(rejection?.symbols == "fn" + combo(kVK_ANSI_J, ctrl | shift).symbols)
        #expect(rejection?.spoken.hasPrefix("Function-Control-Shift-") == true)
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Return), modifiers: ctrl | shift, function: true) == .rejected(.functionModifier))
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Return), modifiers: ctrl, function: true) == .rejected(.functionModifier))
        #expect(fake.calls == before)
        #expect(fake.registered == [dflt])
        #expect(shortcut.status == .registered(dflt))
        #expect(ShortcutText.problem(.functionModifier) == "fn(지구본)을 함께 누른 조합은 쓸 수 없음 (fn 없이 누르세요)")
        // 같은 키를 fn 없이 누르면 그대로 받음.
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_ANSI_J), modifiers: ctrl | opt, function: false) == .changed(ctrlOptJ))
    }

    @Test("기록: 기능 키·방향 키는 AppKit 이 늘 붙이는 fn 을 무시하고 받음")
    func recorderAcceptsIntrinsicFunctionKeys() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        let f19 = combo(kVK_F19, ctrl | shift), left = combo(kVK_LeftArrow, ctrl | opt), fwd = combo(kVK_ForwardDelete, ctrl | opt)
        for c in [f19, left, fwd] {
            shortcut.beginRecording()
            #expect(shortcut.recorderKeyDown(keyCode: c.keyCode, modifiers: c.modifiers, function: true) == .changed(c), "\(name(c))")
            #expect(fake.registered == [c])
        }
    }

    @Test("AppKit 키 입력의 fn 표시를 버리지 않고 넘김 (보통 키 거절, F 키는 받음)")
    func appKitFunctionFlagMapping() throws {
        func event(_ key: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                          context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false,
                                          keyCode: UInt16(key)))
        }
        let fnJ = RecorderKeyMonitor.input(from: try event(kVK_ANSI_J, [.control, .shift, .function]))
        #expect(fnJ.keyCode == UInt32(kVK_ANSI_J) && fnJ.modifiers == ctrl | shift && fnJ.function)
        let plainJ = RecorderKeyMonitor.input(from: try event(kVK_ANSI_J, [.control, .shift]))
        #expect(!plainJ.function)
        let f19 = RecorderKeyMonitor.input(from: try event(kVK_F19, [.control, .shift, .function]))
        #expect(f19.function && f19.keyCode == UInt32(kVK_F19))

        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake)
        shortcut.activate()
        shortcut.beginRecording()
        #expect(shortcut.recorderKeyDown(keyCode: fnJ.keyCode, modifiers: fnJ.modifiers, function: fnJ.function) == .rejected(.functionModifier))
        #expect(shortcut.recorderKeyDown(keyCode: f19.keyCode, modifiers: f19.modifiers, function: f19.function) == .changed(combo(kVK_F19, ctrl | shift)))
    }

    @Test("⌃↩ 를 기록하면 바뀌고 저장·다시 실행해도 유지, 기본값으로 ⌃⇧↩ 복귀")
    func controlReturnChoice() {
        let store = PreferenceStore.volatile()
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake, store: store)
        shortcut.activate()
        shortcut.beginRecording()
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Return), modifiers: ctrl) == .changed(.controlReturn))
        #expect(fake.calls.suffix(3) == ["try ⌃↩", "register ⌃↩", "unregister ⌃⇧↩"])
        #expect(ShortcutText.menuLine(shortcut.status) == "다른 앱에서도 ⌃↩")
        #expect(ShortcutText.accessibilityHint(shortcut.status) == "단축키 Command-Return. 다른 앱에서도 Control-Return")
        shortcut.shutdown()
        let fake2 = FakeRegistrar()
        let next = makeShortcut(fake2, store: store)
        #expect(next.combo == .controlReturn)
        next.activate()
        #expect(next.status == .registered(.controlReturn))
        #expect(next.resetToDefault() == .changed(from: .controlReturn, to: dflt))
    }

    @Test("⌃↩ 가 macOS 키보드 단축키에 켜져 있으면(이 Mac 실측) 거절하고 쓰던 조합 유지, 계속 기록")
    func controlReturnSystemConflict() {
        let fake = FakeRegistrar()
        let shortcut = makeShortcut(fake, system: [.init(keyCode: UInt32(kVK_Return), modifiers: ctrl, enabled: true)])
        shortcut.activate()
        shortcut.beginRecording()
        #expect(shortcut.recorderKeyDown(keyCode: UInt32(kVK_Return), modifiers: ctrl) == .rejected(.macOSShortcut))
        #expect(shortcut.isRecording)
        #expect(fake.registered == [dflt])
        #expect(!fake.calls.contains("try ⌃↩"))
        // 기본 ⌃⇧↩ 는 같은 목록과 겹치지 않음.
        #expect(shortcut.status == .registered(dflt))
    }
}

// MARK: - 단축키로 시작할 때 자막 창 열기

@Suite("단축키로 시작할 때 자막 창", .serialized)
@MainActor
struct ShortcutCaptionsTests {
    private func withPreferences<T>(_ store: PreferenceStore, _ body: () async throws -> T) async rethrows -> T {
        let saved = Preferences.store
        Preferences.store = store
        defer { Preferences.store = saved }
        return try await body()
    }

    private func demoStore(_ args: [String] = [], extra: [String: Any] = [:]) -> (LaunchOptions, PreferenceStore) {
        let options = LaunchOptions.parse(["Maju", "--ui-demo", "--demo-empty"] + args)
        return (options, .volatile(Preferences.seed(for: options.demo!).merging(extra) { $1 }))
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { Issue.record("시간 초과"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("기본은 켬 (새 설치·이전 설치). 끄면 저장, 다시 켜면 저장값 지움. 전역 단축키 끄기와 따로")
    func preference() async {
        // 이전 빌드 설치: 전역 단축키를 끄고 조합을 바꿔 둔 저장소에도 이 설정 값은 없음 → 켬.
        let (options, store) = demoStore(extra: [GlobalShortcut.Keys.off: true])
        await withPreferences(store) {
            let model = AppModel(options: options)
            #expect(model.showsCaptionsOnShortcutStart)
            #expect(!model.shortcut.enabled)
            model.showsCaptionsOnShortcutStart = false
            #expect(store.bool(forKey: AppModel.captionsOffKey))
            #expect(!AppModel(options: options).showsCaptionsOnShortcutStart) // 다시 실행해도 꺼짐
            model.showsCaptionsOnShortcutStart = true
            #expect(store.string(forKey: AppModel.captionsOffKey) == nil && !store.bool(forKey: AppModel.captionsOffKey))
            #expect(store.bool(forKey: GlobalShortcut.Keys.off)) // 전역 단축키 설정은 그대로
        }
    }

    @Test("전역 단축키: 시작에 한 번만 열기. 누른 채 반복·처리 중 누름·정지·통역 중 설정 바꾸기에는 열지 않음")
    func globalShortcut() async throws {
        let (options, store) = demoStore()
        try await withPreferences(store) {
            let model = AppModel(options: options)
            var reveals = 0
            model.revealCaptions = { reveals += 1; return .opened }
            let fake = FakeRegistrar()
            let shortcut = makeShortcut(fake)
            shortcut.onPress = { _ = model.toggleFromShortcut() }
            shortcut.activate()

            fake.press(dflt)
            fake.press(dflt) // 누른 채 반복
            #expect(model.toggleFromShortcut() == .ignoredPending)
            try await waitUntil { model.session.phase == .running && !model.shortcutBusy }
            #expect(reveals == 1)
            fake.release(dflt)

            // 통역 중 설정을 껐다 켜도 열지 않음.
            model.showsCaptionsOnShortcutStart = false
            model.showsCaptionsOnShortcutStart = true
            try await Task.sleep(for: .milliseconds(50))
            #expect(reveals == 1)

            fake.press(dflt); fake.release(dflt) // 정지
            try await waitUntil { model.session.phase == .idle && !model.shortcutBusy }
            #expect(reveals == 1)

            // 끄면 시작해도 열지 않음.
            model.showsCaptionsOnShortcutStart = false
            fake.press(dflt); fake.release(dflt)
            try await waitUntil { model.session.phase == .running && !model.shortcutBusy }
            #expect(reveals == 1)
            await model.session.stop()
        }
    }

    @Test("⌘↩·통역 메뉴: 시작하면 열기(전역 단축키를 꺼도), 정지·자동 반복에는 열지 않음. 시작 버튼(toggle)은 열지 않음")
    func command() async throws {
        let (options, store) = demoStore(extra: [GlobalShortcut.Keys.off: true])
        try await withPreferences(store) {
            let model = AppModel(options: options)
            var reveals = 0
            model.revealCaptions = { reveals += 1; return .opened }

            model.toggleFromCommand()
            try await waitUntil { model.session.phase == .running }
            try await Task.sleep(for: .milliseconds(20))
            #expect(reveals == 1)
            model.toggleFromCommand(isRepeat: true) // 누른 채 반복: 정지하지 않음
            try await Task.sleep(for: .milliseconds(50))
            #expect(model.session.phase == .running)
            model.toggleFromCommand() // 정지
            try await waitUntil { model.session.phase == .idle }
            #expect(reveals == 1)

            // 툴바·메뉴 막대 창·자막 창의 시작 버튼은 그대로: 시작/정지만.
            model.toggle()
            try await waitUntil { model.session.phase == .running }
            try await Task.sleep(for: .milliseconds(50))
            #expect(reveals == 1)
            model.toggle()
            try await waitUntil { model.session.phase == .idle }
        }
    }

    @Test("시작하지 못하면(Gemini Live 인데 키 없음) 단축키·⌘↩ 모두 열지 않음")
    func failedStart() async throws {
        let (options, store) = demoStore(["--demo-scope=3", "--demo-no-key"])
        try await withPreferences(store) {
            let model = AppModel(options: options)
            var reveals = 0
            model.revealCaptions = { reveals += 1; return .opened }
            #expect(model.toggleFromShortcut() == .start)
            try await waitUntil { !model.shortcutBusy }
            model.toggleFromCommand()
            try await waitUntil { model.session.errorMessage != nil }
            try await Task.sleep(for: .milliseconds(50))
            #expect(model.session.phase == .idle)
            #expect(reveals == 0)
        }
    }

    @Test("세션 start() 는 이 호출이 시작했을 때만 true (이미 통역 중·실패·시작 중 정지는 false)")
    func startResult() async throws {
        let (options, store) = demoStore()
        try await withPreferences(store) {
            let model = AppModel(options: options)
            #expect(await model.session.start())
            #expect(await model.session.start() == false)
            await model.session.stop()

            // 시작 중에 정지(⌘↩ 를 다시 누름 등): 시작은 끝나더라도 false → 자막 창을 열지 않음.
            let start = Task { await model.session.start() }
            let stop = Task { await model.session.stop() }
            #expect(await start.value == false)
            await stop.value
            #expect(model.session.phase == .idle)

            var reveals = 0
            model.revealCaptions = { reveals += 1; return .opened }
            model.toggleFromCommand()
            let stopWhileStarting = Task { await model.session.stop() } // 시작이 끝나기 전에 정지 (툴바·⌘↩ 등)
            await stopWhileStarting.value
            try await waitUntil { model.session.phase == .idle }
            try await Task.sleep(for: .milliseconds(50))
            #expect(reveals == 0)
        }
        let (failing, failingStore) = demoStore(["--demo-scope=3", "--demo-no-key"])
        await withPreferences(failingStore) {
            #expect(await AppModel(options: failing).session.start() == false)
        }
    }

    @Test("자막 창 전역 단축키: 기본 ⌃⇧K, 별도 키 저장, 통역 단축키와 교차 충돌 거부")
    func captionsGlobalShortcutAndCrossConflict() {
        let store = PreferenceStore.volatile()
        let toggleReg = FakeRegistrar()
        let captionsReg = FakeRegistrar()
        let toggle = GlobalShortcut(registrar: toggleReg, configuration: .app, store: store, systemShortcuts: { [] })
        let captions = GlobalShortcut(registrar: captionsReg, configuration: .captions, store: store, systemShortcuts: { [] })

        toggle.conflictName = { candidate in
            captions.enabled && captions.combo == candidate ? "자막 창 보기/닫기 \(candidate.symbols)" : nil
        }
        captions.conflictName = { candidate in
            toggle.enabled && toggle.combo == candidate ? "통역 시작/정지 \(candidate.symbols)" : nil
        }

        toggle.activate()
        captions.activate()

        #expect(toggle.status == .registered(.defaultToggle))
        #expect(captions.status == .registered(.defaultCaptions))
        #expect(ShortcutText.captionsShortcutSymbol(captions) == HotKeyCombo.defaultCaptions.symbols)

        // 서로 같은 조합으로 바꾸려 하면 거부하고 기존 등록을 유지
        let rejected = captions.change(to: .defaultToggle)
        if case .rejected(let c, .majuShortcut, let kept) = rejected {
            #expect(c == .defaultToggle)
            #expect(kept == .defaultCaptions)
        } else {
            Issue.record("Expected cross-shortcut conflict rejection, got \(rejected)")
        }
        #expect(captions.combo == .defaultCaptions)

        // 자막 창 단축키를 ⌃⌥K 로 바꾸면 captionsCombo 키에만 저장되고 toggleShortcut 은 그대로 유지
        let ctrlOptK = HotKeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: HotKeyCombo.control | HotKeyCombo.option)
        let changed = captions.change(to: ctrlOptK)
        #expect(changed == .changed(from: .defaultCaptions, to: ctrlOptK))
        #expect(GlobalShortcut.savedCombo(in: store, configuration: .captions) == ctrlOptK)
        #expect(GlobalShortcut.savedCombo(in: store, configuration: .app) == .defaultToggle)

        // 자막 창 단축키를 꺼도 통역 단축키는 계속 켜짐
        captions.setEnabled(false)
        #expect(captions.status == .off)
        #expect(ShortcutText.captionsShortcutSymbol(captions) == nil)
        #expect(toggle.status == .registered(.defaultToggle))

        // 다시 켜고 누르면 onPress 호출
        captions.setEnabled(true)
        var toggledCount = 0
        captions.onPress = { toggledCount += 1 }
        captionsReg.press(ctrlOptK)
        #expect(toggledCount == 1)
    }
}
