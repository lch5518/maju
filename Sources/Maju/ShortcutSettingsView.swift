import AppKit
import MajuCore
import SwiftUI

// 설정 › 단축키: 다른 앱을 쓰는 중에도 시작/정지하는 전역 단축키 (켜기/끄기, 직접 기록, 기본값, 실제 등록 상태)와
// 단축키로 시작할 때 자막 창 열기.

struct ShortcutSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    static var captionsTitle: String { captionsTitle(AppLanguage.active) }
    static func captionsTitle(_ lang: AppLanguage) -> String {
        lang.t("단축키로 통역을 시작할 때 자막 창 열기", "Open caption window when starting with a shortcut")
    }

    var body: some View {
        let shortcut = model.shortcut
        let captionsShortcut = model.captionsShortcut
        let _ = shortcut.layoutRevision
        let _ = captionsShortcut.layoutRevision
        let captionsLabel = Self.captionsTitle(lang)
        Form {
            DemoSettingsNote()
            if model.options.demo?.hotKeyTest == true {
                Section {
                    Label(L("검사용 데모: 검사 전용 키(F16–F19)만 등록하고, 단축키 설정은 별도 검사 저장소에 둡니다.",
                            "Test demo: only registers test keys (F16–F19) and stores shortcut settings in a separate test domain.",
                            lang: lang),
                          systemImage: "testtube.2")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Section {
                Toggle(L("다른 앱에서도 단축키로 시작/정지", "Start/stop from other apps", lang: lang),
                       isOn: Binding(get: { shortcut.enabled }, set: { shortcut.setEnabled($0) }))
                    // 묶인 Form 의 스위치는 이름 없는 AXCheckBox 로 나옴(실측): VoiceOver 이름을 직접 붙입니다.
                    .accessibilityLabel(L("다른 앱에서도 단축키로 시작/정지", "Start/stop from other apps", lang: lang))
                    .disabled(shortcut.status == .notInThisProcess)
                LabeledContent(L("단축키", "Shortcut", lang: lang)) {
                    ShortcutRecorderField(shortcut: shortcut, otherShortcut: captionsShortcut)
                }
                LabeledContent(L("상태", "Status", lang: lang)) {
                    HStack(spacing: 8) {
                        ShortcutStatusLabel(status: shortcut.status)
                        if shortcut.canRetry {
                            Button(L("다시 확인", "Retry", lang: lang)) { shortcut.retry() }
                                .help(L("다른 앱이 조합을 놓았거나 macOS 단축키를 바꿨다면 같은 조합을 다시 등록합니다",
                                        "Try registering the same shortcut again after freeing it in macOS or another app",
                                        lang: lang))
                        }
                    }
                }
                ShortcutEditMessage(shortcut: shortcut)
            } header: {
                Text(L("다른 앱에서 시작/정지", "Global Shortcut", lang: lang))
            } footer: {
                Text(L("마주가 실행 중이면(창을 모두 닫아도 메뉴 막대에 있으면) 다른 앱이 앞에 있어도 이 조합으로 연속 통역을 시작/정지합니다. 마주를 앞으로 가져오지 않고 추가 권한이 필요 없습니다. 한 번 누르면 한 번만 바뀌며, 누른 채 있거나 시작 중·정지 중에 누른 것은 무시합니다.",
                       "While Maju is running (even with all windows closed, as long as it is in the menu bar), this shortcut starts or stops interpreting from any app without stealing focus or requiring extra permissions. Key repeats and presses during transitions are ignored.",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Toggle(L("다른 앱에서도 단축키로 자막 창 열기/닫기", "Show/close caption window from other apps", lang: lang),
                       isOn: Binding(get: { captionsShortcut.enabled }, set: { captionsShortcut.setEnabled($0) }))
                    .accessibilityLabel(L("다른 앱에서도 단축키로 자막 창 열기/닫기", "Show/close caption window from other apps", lang: lang))
                    .disabled(captionsShortcut.status == .notInThisProcess)
                LabeledContent(L("자막 창 단축키", "Caption Window Shortcut", lang: lang)) {
                    ShortcutRecorderField(shortcut: captionsShortcut, otherShortcut: shortcut)
                }
                LabeledContent(L("상태", "Status", lang: lang)) {
                    HStack(spacing: 8) {
                        ShortcutStatusLabel(status: captionsShortcut.status)
                        if captionsShortcut.canRetry {
                            Button(L("다시 확인", "Retry", lang: lang)) { captionsShortcut.retry() }
                                .help(L("다른 앱이 조합을 놓았거나 macOS 단축키를 바꿨다면 같은 조합을 다시 등록합니다",
                                        "Try registering the same shortcut again after freeing it in macOS or another app",
                                        lang: lang))
                        }
                    }
                }
                ShortcutEditMessage(shortcut: captionsShortcut)
                Toggle(captionsLabel, isOn: Binding(get: { model.showsCaptionsOnShortcutStart },
                                                    set: { model.showsCaptionsOnShortcutStart = $0 }))
                    .accessibilityLabel(captionsLabel)
            } header: {
                Text(L("자막 창", "Caption Window", lang: lang))
            } footer: {
                Text(L("노션 등 다른 앱을 쓰는 중에도 \(captionsShortcut.combo.symbols)로 항상 위 자막 창을 바로 열고 닫습니다(포커스를 빼앗지 않음). 또한 전역 단축키나 마주 안의 ⌘↩·통역 메뉴로 통역을 시작할 때 자막 창을 자동으로 띄울지 고를 수 있습니다.",
                       "Use \(captionsShortcut.combo.symbols) from Notion or any other app to toggle the always-on-top caption window without stealing focus. You can also choose whether starting with a shortcut opens the caption window automatically.",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Label(L("⌃ 또는 ⌘ 를 포함한 수정 키 두 개 이상과 키 하나 (예: ⌃⇧↩, ⌃⌥M). 두 키 조합은 ⌃↩ 만 받습니다. 수정 키 없는 키, ⇧·⌥ 만 쓴 글자, 그 밖의 수정 키 하나짜리 조합, fn(지구본)을 함께 누른 글자 키는 받지 않습니다.",
                        "Use a key with at least two modifiers including ⌃ or ⌘ (e.g. ⌃⇧↩, ⌃⌥M). Only ⌃↩ is accepted as a two-key shortcut. Bare keys, ⇧/⌥-only letters, other single-modifier combos, and letter keys with fn (Globe) are rejected.",
                        lang: lang),
                      systemImage: "keyboard")
                Label(L("마주 안 단축키(⌘↩ 등)와 흔한 macOS 표준 단축키는 받지 않습니다. macOS 키보드 단축키에 켜져 있거나 다른 앱이 독점 등록한 조합은 등록하지 않고 이유를 보여 주며, 쓰던 조합은 그대로 동작합니다.",
                        "In-app Maju shortcuts (like ⌘↩) and common macOS shortcuts are not allowed. Shortcuts enabled in macOS Keyboard Shortcuts or registered exclusively by another app are rejected with a reason while keeping your current shortcut active.",
                        lang: lang),
                      systemImage: "checkmark.shield")
                Label(L("macOS나 다른 앱이 이미 가로채는 조합은 눌러도 그쪽이 반응하고 여기에 기록되지 않습니다. 다른 앱 안에서만 쓰는 단축키, 독점하지 않은 등록, 키 재배치 도구(Karabiner 등)의 조합은 macOS가 알려 주지 않으니, 누를 때 다른 앱도 반응하면 다른 조합을 고르거나 끄세요.",
                        "Shortcuts already intercepted by macOS or another app won't reach this recorder. macOS cannot detect app-local shortcuts, non-exclusive hotkeys, or remapping tools (like Karabiner); if another app responds too, choose a different shortcut or disable this one.",
                        lang: lang),
                      systemImage: "questionmark.circle")
                Label(L("글자 키는 지금 ASCII 자판(\(KeyboardLayout.asciiLayoutName ?? "ABC")) 글자로 보여 줍니다. 한글 입력 중에도 같은 키입니다.",
                        "Letter keys are displayed using your current ASCII keyboard layout (\(KeyboardLayout.asciiLayoutName ?? "ABC")). The physical key stays the same when typing in Korean.",
                        lang: lang),
                      systemImage: "globe")
            } header: {
                Text(L("새 조합 규칙과 겹침", "Shortcut Rules & Conflicts", lang: lang))
            }
            Section(L("마주 안에서", "In Maju", lang: lang)) {
                LabeledContent(L("통역 시작/정지", "Start/Stop Interpreting", lang: lang), value: "⌘↩")
            }
        }
        .formStyle(.grouped)
    }
}

/// 지금 조합을 보여 주고, 누르면 새 조합을 기록하는 칸 + 취소 + 기본값.
private struct ShortcutRecorderField: View {
    let shortcut: GlobalShortcut
    var otherShortcut: GlobalShortcut? = nil
    @Environment(\.appLanguage) private var lang
    @ViewState private var monitor = RecorderKeyMonitor()

    var body: some View {
        let recording = shortcut.recording
        HStack(spacing: 8) {
            Button {
                if shortcut.isRecording {
                    shortcut.cancelRecording()
                } else {
                    otherShortcut?.cancelRecording()
                    shortcut.beginRecording()
                }
            } label: {
                Text(fieldText(recording))
                    .font(recording == nil ? .body.weight(.semibold) : .body)
                    .foregroundStyle(recording == nil ? Theme.text : Theme.accentText)
                    .frame(minWidth: 168)
            }
            .buttonStyle(.bordered)
            .disabled(!shortcut.canEdit)
            .help(recording == nil
                  ? L("누르고 새 조합을 누르면 바뀝니다", "Click and press a new key combination", lang: lang)
                  : L("새 조합을 누르세요. 취소: esc", "Press a new combination. Press Esc to cancel", lang: lang))
            .accessibilityLabel(L("전역 단축키", "Global shortcut", lang: lang))
            .accessibilityValue(recording == nil
                                ? shortcut.combo.spoken
                                : L("기록 중. 새 조합을 누르세요", "Recording. Press a new combination", lang: lang))
            .accessibilityHint(recording == nil
                               ? L("누르면 새 조합을 기록합니다", "Press to record a new combination", lang: lang)
                               : L("Escape 를 누르면 취소합니다", "Press Escape to cancel", lang: lang))
            if recording != nil {
                Button(L("취소", "Cancel", lang: lang)) { shortcut.cancelRecording() }
                    .accessibilityLabel(L("단축키 기록 취소", "Cancel shortcut recording", lang: lang))
            }
            Button(L("기본값", "Default", lang: lang)) { shortcut.resetToDefault() }
                .disabled(!shortcut.canEdit || (shortcut.isDefault && shortcut.registeredCombo != nil))
                .help(L("기본 조합 \(shortcut.configuration.defaultCombo.symbols) 로 되돌립니다 (쓸 수 없으면 지금 조합 유지)",
                        "Restore default \(shortcut.configuration.defaultCombo.symbols) (keeps current shortcut if unavailable)",
                        lang: lang))
                .accessibilityLabel(L("기본값으로 되돌리기", "Reset to default", lang: lang))
                .accessibilityHint(L("기본 조합 \(shortcut.configuration.defaultCombo.spoken)",
                                     "Default shortcut \(shortcut.configuration.defaultCombo.spoken)", lang: lang))
        }
        .onChange(of: shortcut.isRecording) { _, now in
            if now {
                monitor.start(shortcut)
                announce(L("새 단축키를 누르세요. 취소하려면 Escape.", "Press a new shortcut. Press Escape to cancel.", lang: lang))
            } else {
                monitor.stop()
            }
        }
        .onChange(of: shortcut.recording?.rejection) { _, rejection in
            if let rejection { announce("\(rejection.spoken): \(ShortcutText.problem(rejection.problem, lang: lang))") }
        }
        .onChange(of: shortcut.lastEdit) { _, edit in
            if let edit { announce(ShortcutText.edit(edit, lang: lang)) }
        }
        .onDisappear {
            shortcut.cancelRecording()
            monitor.stop()
        }
    }

    private func fieldText(_ recording: GlobalShortcut.Recording?) -> String {
        guard let recording else { return shortcut.combo.symbols }
        let held = (recording.heldFunction ? "fn" : "") + HotKeyCombo.modifierSymbols(recording.heldModifiers)
        return held.isEmpty ? L("새 조합을 누르세요…", "Press shortcut…", lang: lang) : "\(held)…"
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// 기록 중 거절 이유 또는 마지막으로 바꾸려 한 결과 한 줄.
private struct ShortcutEditMessage: View {
    let shortcut: GlobalShortcut
    @Environment(\.appLanguage) private var lang

    var body: some View {
        if let recording = shortcut.recording {
            if let rejection = recording.rejection {
                TintedLabel(text: L("\(rejection.symbols): \(ShortcutText.problem(rejection.problem, lang: lang)). 다른 조합을 누르거나 esc 로 취소하세요.",
                                    "\(rejection.symbols): \(ShortcutText.problem(rejection.problem, lang: lang)). Try another combination or press Esc to cancel.",
                                    lang: lang),
                            symbol: "exclamationmark.triangle.fill", tint: Theme.warning)
            } else {
                TintedLabel(text: L("새 조합을 누르세요. esc 로 취소합니다. 기록하는 동안에는 단축키로 통역이 시작/정지되지 않습니다.",
                                    "Press a new shortcut, or Esc to cancel. Interpreting will not toggle while recording.",
                                    lang: lang),
                            symbol: "record.circle", tint: Theme.accentText, ink: Theme.textSecondary)
            }
        } else if let edit = shortcut.lastEdit {
            switch edit {
            case .changed:
                TintedLabel(text: ShortcutText.edit(edit, lang: lang), symbol: "checkmark.circle.fill", tint: Theme.success)
            case .rejected:
                TintedLabel(text: ShortcutText.edit(edit, lang: lang), symbol: "exclamationmark.triangle.fill", tint: Theme.warning)
            case .unchanged, .cancelled:
                TintedLabel(text: ShortcutText.edit(edit, lang: lang), symbol: "info.circle", tint: Theme.textSecondary, ink: Theme.textSecondary)
            }
        }
    }
}

/// 전역 단축키 상태 (설정 한 줄).
struct ShortcutStatusLabel: View {
    let status: GlobalShortcut.Status
    @Environment(\.appLanguage) private var lang

    var body: some View {
        switch status {
        case .registered(let combo):
            TintedLabel(text: ShortcutText.status(status, lang: lang), symbol: "checkmark.circle.fill", tint: Theme.success)
                .accessibilityLabel(L("\(combo.spoken) 사용 중", "\(combo.spoken) active", lang: lang))
        case .unavailable(let combo, let problem):
            TintedLabel(text: ShortcutText.status(status, lang: lang), symbol: "exclamationmark.triangle.fill", tint: Theme.warning)
                .accessibilityLabel(L("\(combo.spoken) 등록하지 못함: \(ShortcutText.problem(problem, lang: lang))",
                                      "Could not register \(combo.spoken): \(ShortcutText.problem(problem, lang: lang))",
                                      lang: lang))
        case .notInThisProcess:
            TintedLabel(text: ShortcutText.status(status, lang: lang), symbol: "theatermasks", tint: Theme.textSecondary, ink: Theme.textSecondary)
        case .off, .pending:
            Text(ShortcutText.status(status, lang: lang))
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

/// 기호만 상태 색, 글자는 본문색(작은 글자 대비 4.5:1 이상 유지).
struct TintedLabel: View {
    let text: String
    let symbol: String
    let tint: Color
    var ink: Color = Theme.text

    var body: some View {
        Label {
            Text(text).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

/// 기록하는 동안만 이 앱의 키 입력을 받습니다 (`NSEvent` 로컬 모니터: 권한 없음, 다른 앱의 키는 보지 않음).
/// 받은 키는 삼켜서 ⌘↩ 같은 메뉴 단축키나 글자 입력으로 가지 않습니다. 앱이나 창이 비활성이 되면 기록을 취소합니다.
@MainActor
final class RecorderKeyMonitor {
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    func start(_ shortcut: GlobalShortcut) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak shortcut] event in
            guard let shortcut, shortcut.isRecording else { return event }
            let input = Self.input(from: event)
            if event.type == .flagsChanged {
                shortcut.recorderModifiersChanged(input.modifiers, function: input.function)
                return event
            }
            if !event.isARepeat {
                shortcut.recorderKeyDown(keyCode: input.keyCode, modifiers: input.modifiers, function: input.function)
            }
            return nil
        }
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak shortcut] _ in
                MainActor.assumeIsolated { shortcut?.cancelRecording() }
            })
        }
    }

    /// AppKit 키 입력 → 가상 키 코드, Carbon ⌃⌥⇧⌘, fn(지구본) 여부. fn 은 버리지 않고 따로 넘겨 보통 키에서 거절하게 합니다.
    static func input(from event: NSEvent) -> (keyCode: UInt32, modifiers: UInt32, function: Bool) {
        let flags = event.modifierFlags
        return (event.type == .flagsChanged ? 0 : UInt32(event.keyCode), flags.carbonModifiers, flags.contains(.function))
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }
}
