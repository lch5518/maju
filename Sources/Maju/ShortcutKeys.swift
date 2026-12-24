import AppKit
import Carbon.HIToolbox
import Foundation
import MajuCore

// 전역 단축키의 키 조합: 저장 형식, 화면 표기(자판 배열 반영), 쓸 수 있는 조합 규칙, macOS 단축키와의 겹침.

/// 키 조합 하나 (Carbon 가상 키 코드 + Carbon 수정 키 ⌃⌥⇧⌘).
/// 가상 키 코드는 자판의 물리적 위치입니다. 화면 글자는 지금 쓰는 ASCII 자판으로 바꿔 보여 줍니다.
struct HotKeyCombo: Hashable, Sendable, Codable {
    let keyCode: UInt32
    let modifiers: UInt32

    static let control = UInt32(controlKey)
    static let option = UInt32(optionKey)
    static let shift = UInt32(shiftKey)
    static let command = UInt32(cmdKey)
    /// ⌃⌥⇧⌘ 만 씁니다 (Caps Lock·fn 은 저장하지 않음).
    static let modifierMask = control | option | shift | command

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.modifierMask
    }

    /// 기본 조합: ⌃⇧↩ (Control-Shift-Return). 마주 안의 ⌘↩ 와 다르고, 글자 입력과 겹치지 않습니다.
    static let defaultToggle = HotKeyCombo(keyCode: UInt32(kVK_Return), modifiers: control | shift)
    /// 자막 창 보기/닫기 기본 조합: ⌃⇧K (Control-Shift-K). 노션 등 다른 앱의 ⌘K/⇧⌘K 와 겹치지 않습니다.
    static let defaultCaptions = HotKeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: control | shift)
    /// 직접 고를 수 있는 유일한 두 키 조합: ⌃↩ (Control-Return). 기본값은 아닙니다.
    static let controlReturn = HotKeyCombo(keyCode: UInt32(kVK_Return), modifiers: control)

    private enum CodingKeys: String, CodingKey { case keyCode, modifiers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(keyCode: try c.decode(UInt32.self, forKey: .keyCode), modifiers: try c.decode(UInt32.self, forKey: .modifiers))
    }

    var has: (control: Bool, option: Bool, shift: Bool, command: Bool) {
        (modifiers & Self.control != 0, modifiers & Self.option != 0, modifiers & Self.shift != 0, modifiers & Self.command != 0)
    }

    var modifierCount: Int { [has.control, has.option, has.shift, has.command].filter { $0 }.count }

    /// "⌃⌥⇧⌘" (Apple 표기 순서: Control, Option, Shift, Command).
    var modifierSymbols: String { Self.modifierSymbols(modifiers) }

    static func modifierSymbols(_ modifiers: UInt32) -> String {
        var s = ""
        if modifiers & control != 0 { s += "⌃" }
        if modifiers & option != 0 { s += "⌥" }
        if modifiers & shift != 0 { s += "⇧" }
        if modifiers & command != 0 { s += "⌘" }
        return s
    }

    /// 화면 표기 (예: "⌃⇧↩", 프랑스어 자판에서 가상 키 Q 위치는 "⌃⇧A").
    @MainActor var symbols: String { symbols(layout: KeyboardLayout.asciiCharacter) }

    /// VoiceOver 이름 (예: "Control-Shift-Return").
    @MainActor var spoken: String { spoken(layout: KeyboardLayout.asciiCharacter) }

    func symbols(layout: (UInt32) -> String?) -> String {
        modifierSymbols + KeyNames.symbol(keyCode, layout: layout)
    }

    func spoken(layout: (UInt32) -> String?) -> String {
        var parts: [String] = []
        if has.control { parts.append("Control") }
        if has.option { parts.append("Option") }
        if has.shift { parts.append("Shift") }
        if has.command { parts.append("Command") }
        return (parts + [KeyNames.spoken(keyCode, layout: layout)]).joined(separator: "-")
    }
}

/// 키 이름. 글자를 내는 키는 자판 배열을 따르고, 나머지는 Apple 메뉴 표기 기호를 씁니다.
enum KeyNames {
    /// 글자를 내지 않는 키: (기호, VoiceOver 이름).
    static let special: [UInt32: (String, String)] = {
        var t: [Int: (String, String)] = [
            kVK_Return: ("↩", "Return"), kVK_ANSI_KeypadEnter: ("⌤", "Enter"), kVK_Tab: ("⇥", "Tab"),
            kVK_Space: ("Space", "Space"), kVK_Delete: ("⌫", "Delete"), kVK_ForwardDelete: ("⌦", "Forward Delete"),
            kVK_Escape: ("⎋", "Escape"), kVK_LeftArrow: ("←", "Left Arrow"), kVK_RightArrow: ("→", "Right Arrow"),
            kVK_UpArrow: ("↑", "Up Arrow"), kVK_DownArrow: ("↓", "Down Arrow"), kVK_Home: ("↖", "Home"),
            kVK_End: ("↘", "End"), kVK_PageUp: ("⇞", "Page Up"), kVK_PageDown: ("⇟", "Page Down"), kVK_Help: ("Help", "Help"),
        ]
        for (i, code) in functionKeys.enumerated() { t[Int(code)] = ("F\(i + 1)", "F\(i + 1)") }
        return Dictionary(uniqueKeysWithValues: t.map { (UInt32($0.key), $0.value) })
    }()

    /// F1–F20 의 가상 키 코드 (차례대로).
    static let functionKeys: [UInt32] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ].map(UInt32.init)

    /// 실제 가상 키 코드 범위 (Events.h 의 kVK_ 값 0x00–0x7E). 그 밖의 값(저장값이 깨졌거나 특수 키)은 쓰지 않습니다.
    static let virtualKeyCodes: ClosedRange<UInt32> = 0...0x7E

    /// 단축키로 쓸 수 있는 키: 실제 가상 키 코드이고 수정 키 자체가 아님.
    static func isSupported(_ keyCode: UInt32) -> Bool {
        virtualKeyCodes.contains(keyCode) && !modifierKeys.contains(keyCode)
    }

    /// 기능 키·방향 키처럼 AppKit 이 늘 fn(`.function`) 표시를 붙여 보내는 키.
    /// 이 키들의 fn 은 누른 조합의 일부가 아니므로 기록·macOS 단축키 비교에서 무시합니다.
    static let intrinsicFunctionKeys: Set<UInt32> = Set(functionKeys).union([
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End,
        kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Help,
    ].map(UInt32.init))

    /// 숫자 패드 키 (자판 배열과 상관없이 같은 글자).
    static let keypad: [UInt32: String] = Dictionary(uniqueKeysWithValues: [
        (kVK_ANSI_Keypad0, "0"), (kVK_ANSI_Keypad1, "1"), (kVK_ANSI_Keypad2, "2"), (kVK_ANSI_Keypad3, "3"),
        (kVK_ANSI_Keypad4, "4"), (kVK_ANSI_Keypad5, "5"), (kVK_ANSI_Keypad6, "6"), (kVK_ANSI_Keypad7, "7"),
        (kVK_ANSI_Keypad8, "8"), (kVK_ANSI_Keypad9, "9"), (kVK_ANSI_KeypadDecimal, "."), (kVK_ANSI_KeypadMultiply, "*"),
        (kVK_ANSI_KeypadPlus, "+"), (kVK_ANSI_KeypadMinus, "-"), (kVK_ANSI_KeypadDivide, "/"),
        (kVK_ANSI_KeypadEquals, "="), (kVK_ANSI_KeypadClear, "⌧"),
    ].map { (UInt32($0.0), $0.1) })

    /// 수정 키 자체 (기록할 때 무시).
    static let modifierKeys: Set<UInt32> = Set([
        kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption,
        kVK_Control, kVK_RightControl, kVK_CapsLock, kVK_Function,
    ].map(UInt32.init))

    /// 자판 정보를 읽지 못할 때 쓰는 미국 배열 글자.
    static let ansi: [UInt32: String] = Dictionary(uniqueKeysWithValues: [
        (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"), (kVK_ANSI_E, "E"),
        (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"), (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"),
        (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"),
        (kVK_ANSI_P, "P"), (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
        (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"), (kVK_ANSI_Y, "Y"),
        (kVK_ANSI_Z, "Z"), (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"),
        (kVK_ANSI_4, "4"), (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"),
        (kVK_ANSI_9, "9"), (kVK_ANSI_Equal, "="), (kVK_ANSI_Minus, "-"), (kVK_ANSI_LeftBracket, "["),
        (kVK_ANSI_RightBracket, "]"), (kVK_ANSI_Quote, "'"), (kVK_ANSI_Semicolon, ";"), (kVK_ANSI_Backslash, "\\"),
        (kVK_ANSI_Comma, ","), (kVK_ANSI_Slash, "/"), (kVK_ANSI_Period, "."), (kVK_ANSI_Grave, "`"),
        (kVK_ISO_Section, "§"),
    ].map { (UInt32($0.0), $0.1) })

    static func symbol(_ keyCode: UInt32, layout: (UInt32) -> String?) -> String {
        guard virtualKeyCodes.contains(keyCode) else { return "Key \(keyCode)" } // 검사 전 깨진 값도 그리기만 함
        if let s = special[keyCode] { return s.0 }
        if let k = keypad[keyCode] { return "Keypad \(k)" }
        return character(keyCode, layout: layout) ?? "Key \(keyCode)"
    }

    static func spoken(_ keyCode: UInt32, layout: (UInt32) -> String?) -> String {
        guard virtualKeyCodes.contains(keyCode) else { return "Key \(keyCode)" }
        if let s = special[keyCode] { return s.1 }
        if let k = keypad[keyCode] { return "Keypad \(k)" }
        return character(keyCode, layout: layout) ?? "Key \(keyCode)"
    }

    private static func character(_ keyCode: UInt32, layout: (UInt32) -> String?) -> String? {
        if let c = layout(keyCode), !c.isEmpty { return c.uppercased() }
        return ansi[keyCode]
    }
}

/// 지금 쓰는 자판 배열.
///
/// 단축키 글자는 **현재 ASCII 자판**(TISCopyCurrentASCIICapableKeyboardLayoutInputSource)으로 보여 줍니다.
/// 실측(이 Mac, 한글 2벌식 입력 중): 현재 자판(TISCopyCurrentKeyboardLayoutInputSource)은 2SetHangul 이라
/// 가상 키 J 가 "ㅓ" 로 나오고, ASCII 자판은 ABC 라 "j" 입니다. macOS 메뉴의 단축키 표기처럼 라틴 글자를 씁니다.
@MainActor
enum KeyboardLayout {
    static func asciiCharacter(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return character(for: keyCode, in: source)
    }

    /// 단축키 표기에 쓰는 자판 이름 (예: "com.apple.keylayout.ABC").
    static var asciiLayoutID: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return property(source, kTISPropertyInputSourceID)
    }

    /// 단축키 표기에 쓰는 자판의 보이는 이름 (예: "ABC").
    static var asciiLayoutName: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return property(source, kTISPropertyLocalizedName)
    }

    /// 설치된 자판 하나로 바꿔 본 글자 (자판을 켜거나 바꾸지 않음. 테스트용).
    static func character(for keyCode: UInt32, layoutID: String) -> String? {
        let filter = [kTISPropertyInputSourceID as String: layoutID] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first else { return nil }
        return character(for: keyCode, in: source)
    }

    private static func character(for keyCode: UInt32, in source: TISInputSource) -> String? {
        // UInt16(keyCode) 는 범위 밖 값에서 멈추므로(실측: 저장값 keyCode 70000 → SIGTRAP) 먼저 거릅니다.
        guard KeyNames.virtualKeyCodes.contains(keyCode), let code = UInt16(exactly: keyCode),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> String? in
            guard let base = bytes.baseAddress else { return nil }
            var dead: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self), code,
                                        UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: length)
            // 제어 문자·공백은 글자로 보이지 않으므로 쓰지 않습니다.
            guard s.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespaces.contains($0) })
            else { return nil }
            return s
        }
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
}

/// 조합을 쓸 수 없는 이유.
enum ShortcutProblem: Equatable, Sendable {
    /// ⌃ 또는 ⌘ 를 포함한 수정 키 두 개 이상이 아님 (수정 키 없음·⇧/⌥ 만·수정 키 하나: 글자 입력·편집·다른 앱 명령과 겹침).
    case needsModifiers
    /// 마주 안 단축키와 같음 (이름).
    case majuShortcut(String)
    /// macOS 표준 단축키와 같음 (이름).
    case standardShortcut(String)
    /// macOS 키보드 단축키(시스템 설정)에 켜져 있음.
    case macOSShortcut
    /// 다른 앱이 이미 독점 등록함 (eventHotKeyExistsErr).
    case otherApp
    case failed(Int32)
    /// 검사용 데모는 검사 전용 키만 등록합니다 (실제 단축키를 빼앗지 않도록).
    case testKeysOnly
    /// 단축키가 꺼져 있거나 이 프로세스는 등록하지 않음.
    case notActive
    /// 실제 가상 키 코드가 아니거나 수정 키 자체 (깨진 저장값, 특수 키).
    case unsupportedKey
    /// 글자·Return 같은 보통 키에 fn(지구본)을 함께 누름. Carbon 단축키는 fn 을 구분하지 못해 다른 조합이 등록되므로 받지 않음.
    case functionModifier
}

/// 기록한 조합을 쓸 수 있는지: 맨 글자·⇧ 글자 입력, 마주 안 단축키(⌘↩ 등), 흔한 표준 단축키를 막습니다.
enum ShortcutPolicy {
    struct Reserved: Sendable {
        let combo: HotKeyCombo
        let nameKo: String
        let nameEn: String
        let maju: Bool

        var name: String { name(in: AppLanguage.active) }
        func name(in lang: AppLanguage) -> String { lang.t(nameKo, nameEn) }
    }

    private static let cmd = HotKeyCombo.command, shift = HotKeyCombo.shift
    private static let opt = HotKeyCombo.option, ctrl = HotKeyCombo.control

    /// 가상 키 위치 기준(미국 배열). 마주 메뉴(MajuCommands, 최신 자막으로)와 흔한 macOS 표준 단축키.
    static let reserved: [Reserved] = {
        func r(_ key: Int, _ mods: UInt32, _ ko: String, _ en: String, maju: Bool = true) -> Reserved {
            Reserved(combo: HotKeyCombo(keyCode: UInt32(key), modifiers: mods), nameKo: ko, nameEn: en, maju: maju)
        }
        return [
            r(kVK_Return, cmd, "통역 시작/정지 ⌘↩", "Start/Stop Interpreting ⌘↩"),
            r(kVK_ANSI_KeypadEnter, cmd, "통역 시작/정지 ⌘↩", "Start/Stop Interpreting ⌘↩"),
            r(kVK_ANSI_1, cmd, "방향 자동 감지 ⌘1", "Direction Auto-detect ⌘1"),
            r(kVK_ANSI_2, cmd, "방향 영어 → 한국어 ⌘2", "Direction English → Korean ⌘2"),
            r(kVK_ANSI_3, cmd, "방향 한국어 → 영어 ⌘3", "Direction Korean → English ⌘3"),
            r(kVK_Delete, shift | cmd, "자막 지우기 ⇧⌘⌫", "Clear Captions ⇧⌘⌫"),
            r(kVK_ANSI_Equal, cmd, "자막 글자 크게 ⌘+", "Larger Captions ⌘+"),
            r(kVK_ANSI_Equal, shift | cmd, "자막 글자 크게 ⌘+", "Larger Captions ⌘+"),
            r(kVK_ANSI_Minus, cmd, "자막 글자 작게 ⌘−", "Smaller Captions ⌘−"),
            r(kVK_ANSI_0, cmd, "자막 글자 기본 크기 ⌘0", "Reset Caption Size ⌘0"),
            r(kVK_ANSI_Equal, opt | cmd, "자막 창 글자 크게 ⌥⌘+", "Larger Overlay Captions ⌥⌘+"),
            r(kVK_ANSI_Equal, opt | shift | cmd, "자막 창 글자 크게 ⌥⌘+", "Larger Overlay Captions ⌥⌘+"),
            r(kVK_ANSI_Minus, opt | cmd, "자막 창 글자 작게 ⌥⌘−", "Smaller Overlay Captions ⌥⌘−"),
            r(kVK_DownArrow, cmd, "최신 자막으로 ⌘↓", "Latest Captions ⌘↓"),
            r(kVK_ANSI_Comma, cmd, "설정 ⌘,", "Settings ⌘,"),
            r(kVK_ANSI_Z, shift | cmd, "다시 실행 ⇧⌘Z", "Redo ⇧⌘Z", maju: false),
            r(kVK_ANSI_H, opt | cmd, "다른 앱 가리기 ⌥⌘H", "Hide Others ⌥⌘H", maju: false),
            r(kVK_ANSI_F, ctrl | cmd, "전체 화면 ⌃⌘F", "Full Screen ⌃⌘F", maju: false),
            r(kVK_Space, ctrl | cmd, "이모지와 기호 ⌃⌘Space", "Emoji & Symbols ⌃⌘Space", maju: false),
            r(kVK_Escape, opt | cmd, "강제 종료 ⌥⌘⎋", "Force Quit ⌥⌘⎋", maju: false),
            r(kVK_ANSI_Q, ctrl | cmd, "화면 잠금 ⌃⌘Q", "Lock Screen ⌃⌘Q", maju: false),
            r(kVK_ANSI_Q, shift | cmd, "로그아웃 ⇧⌘Q", "Log Out ⇧⌘Q", maju: false),
            r(kVK_ANSI_Q, opt | shift | cmd, "로그아웃 ⌥⇧⌘Q", "Log Out ⌥⇧⌘Q", maju: false),
            r(kVK_ANSI_W, opt | cmd, "모든 창 닫기 ⌥⌘W", "Close All Windows ⌥⌘W", maju: false),
            r(kVK_ANSI_M, opt | cmd, "모든 창 최소화 ⌥⌘M", "Minimize All Windows ⌥⌘M", maju: false),
        ]
    }()

    /// 쓸 수 있으면 nil. 순서: 실제 키 → 마주·표준 단축키 → ⌃↩ 예외 → 수정 키 규칙.
    static func problem(_ combo: HotKeyCombo, lang: AppLanguage = AppLanguage.active) -> ShortcutProblem? {
        guard KeyNames.isSupported(combo.keyCode) else { return .unsupportedKey }
        if let hit = reserved.first(where: { $0.combo == combo }) {
            let name = hit.name(in: lang)
            return hit.maju ? .majuShortcut(name) : .standardShortcut(name)
        }
        // 두 키 조합은 ⌃↩ 하나만 받습니다 (사용자가 직접 고를 때만. ⌘↩·⇧↩·⌥↩·⌃글자 같은 편집 조합은 그대로 막음).
        if combo == .controlReturn { return nil }
        guard combo.modifierCount >= 2, combo.has.control || combo.has.command else { return .needsModifiers }
        return nil
    }
}

/// macOS 키보드 단축키(시스템 설정 › 키보드 › 키보드 단축키)와 겹치는지. 읽기만 하며 권한이 필요 없습니다.
enum SystemShortcuts {
    struct Entry: Equatable, Sendable {
        var keyCode: UInt32
        var modifiers: UInt32
        var enabled: Bool
    }

    /// Carbon fn 표시 (kEventKeyModifierFnMask).
    static let fnBit: UInt32 = 1 << 17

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

    /// 켜져 있는 macOS 단축키 중 같은 키·같은 ⌃⌥⇧⌘ 조합이 있는지.
    /// fn 은 기능 키·방향 키에서만 무시합니다. 글자 키의 fn(지구본) 단축키는 fn 없는 조합과 겹치지 않습니다.
    static func conflicts(_ combo: HotKeyCombo, in entries: [Entry]) -> Bool {
        entries.contains {
            $0.enabled && $0.keyCode == combo.keyCode
                && ($0.modifiers & HotKeyCombo.modifierMask) == combo.modifiers
                && ($0.modifiers & fnBit == 0 || KeyNames.intrinsicFunctionKeys.contains(combo.keyCode))
        }
    }
}

extension NSEvent.ModifierFlags {
    /// AppKit 수정 키 → Carbon 수정 키 (⌃⌥⇧⌘ 만).
    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if contains(.control) { m |= HotKeyCombo.control }
        if contains(.option) { m |= HotKeyCombo.option }
        if contains(.shift) { m |= HotKeyCombo.shift }
        if contains(.command) { m |= HotKeyCombo.command }
        return m
    }
}
