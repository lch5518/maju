import AppKit
import SwiftUI

// 설정 › 단축키: 다른 앱을 쓰는 중에도 시작/정지하는 전역 단축키 (켜기/끄기, 직접 기록, 기본값, 실제 등록 상태)와
// 단축키로 시작할 때 자막 창 열기.

struct ShortcutSettings: View {
    @Environment(AppModel.self) private var model
    static let captionsTitle = "단축키로 통역을 시작할 때 자막 창 열기"

    var body: some View {
        let shortcut = model.shortcut
        let _ = shortcut.layoutRevision
        Form {
            DemoSettingsNote()
            if model.options.demo?.hotKeyTest == true {
                Section {
                    Label("검사용 데모: 검사 전용 키(F16–F19)만 등록하고, 단축키 설정은 별도 검사 저장소에 둡니다.",
                          systemImage: "testtube.2")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Section {
                Toggle("다른 앱에서도 단축키로 시작/정지",
                       isOn: Binding(get: { shortcut.enabled }, set: { shortcut.setEnabled($0) }))
                    // 묶인 Form 의 스위치는 이름 없는 AXCheckBox 로 나옴(실측): VoiceOver 이름을 직접 붙입니다.
                    .accessibilityLabel("다른 앱에서도 단축키로 시작/정지")
                    .disabled(shortcut.status == .notInThisProcess)
                LabeledContent("단축키") { ShortcutRecorderField(shortcut: shortcut) }
                LabeledContent("상태") {
                    HStack(spacing: 8) {
                        ShortcutStatusLabel(status: shortcut.status)
                        if shortcut.canRetry {
                            Button("다시 확인") { shortcut.retry() }
                                .help("다른 앱이 조합을 놓았거나 macOS 단축키를 바꿨다면 같은 조합을 다시 등록합니다")
                        }
                    }
                }
                ShortcutEditMessage(shortcut: shortcut)
            } header: {
                Text("다른 앱에서 시작/정지")
            } footer: {
                Text("마루가 실행 중이면(창을 모두 닫아도 메뉴 막대에 있으면) 다른 앱이 앞에 있어도 이 조합으로 연속 통역을 시작/정지합니다. 마루를 앞으로 가져오지 않고 추가 권한이 필요 없습니다. 한 번 누르면 한 번만 바뀌며, 누른 채 있거나 시작 중·정지 중에 누른 것은 무시합니다.")
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Toggle(Self.captionsTitle, isOn: Binding(get: { model.showsCaptionsOnShortcutStart },
                                                        set: { model.showsCaptionsOnShortcutStart = $0 }))
                    .accessibilityLabel(Self.captionsTitle)
            } header: {
                Text("자막 창")
            } footer: {
                Text("위 전역 단축키나 마루 안의 ⌘↩·통역 메뉴로 통역을 시작하면 항상 위 자막 창을 띄웁니다. 마루를 앞으로 가져오지 않고, 이미 떠 있으면 위치·크기를 그대로 둡니다. 정지해도 자막 창과 마지막 자막은 남으며, 직접 닫을 수 있습니다. 시작 버튼을 누를 때는 열지 않습니다.")
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Label("⌃ 또는 ⌘ 를 포함한 수정 키 두 개 이상과 키 하나 (예: ⌃⇧↩, ⌃⌥M). 두 키 조합은 ⌃↩ 만 받습니다. 수정 키 없는 키, ⇧·⌥ 만 쓴 글자, 그 밖의 수정 키 하나짜리 조합, fn(지구본)을 함께 누른 글자 키는 받지 않습니다.",
                      systemImage: "keyboard")
                Label("마루 안 단축키(⌘↩ 등)와 흔한 macOS 표준 단축키는 받지 않습니다. macOS 키보드 단축키에 켜져 있거나 다른 앱이 독점 등록한 조합은 등록하지 않고 이유를 보여 주며, 쓰던 조합은 그대로 동작합니다.",
                      systemImage: "checkmark.shield")
                Label("macOS나 다른 앱이 이미 가로채는 조합은 눌러도 그쪽이 반응하고 여기에 기록되지 않습니다. 다른 앱 안에서만 쓰는 단축키, 독점하지 않은 등록, 키 재배치 도구(Karabiner 등)의 조합은 macOS가 알려 주지 않으니, 누를 때 다른 앱도 반응하면 다른 조합을 고르거나 끄세요.",
                      systemImage: "questionmark.circle")
                Label("글자 키는 지금 ASCII 자판(\(KeyboardLayout.asciiLayoutName ?? "ABC")) 글자로 보여 줍니다. 한글 입력 중에도 같은 키입니다.",
                      systemImage: "globe")
            } header: {
                Text("새 조합 규칙과 겹침")
            }
            Section("마루 안에서") {
                LabeledContent("통역 시작/정지", value: "⌘↩")
            }
        }
        .formStyle(.grouped)
    }
}

/// 지금 조합을 보여 주고, 누르면 새 조합을 기록하는 칸 + 취소 + 기본값.
private struct ShortcutRecorderField: View {
    let shortcut: GlobalShortcut
    @ViewState private var monitor = RecorderKeyMonitor()

    var body: some View {
        let recording = shortcut.recording
        HStack(spacing: 8) {
            Button {
                if shortcut.isRecording { shortcut.cancelRecording() } else { shortcut.beginRecording() }
            } label: {
                Text(fieldText(recording))
                    .font(recording == nil ? .body.weight(.semibold) : .body)
                    .foregroundStyle(recording == nil ? Theme.text : Theme.accentText)
                    .frame(minWidth: 168)
            }
            .buttonStyle(.bordered)
            .disabled(!shortcut.canEdit)
            .help(recording == nil ? "누르고 새 조합을 누르면 바뀝니다" : "새 조합을 누르세요. 취소: esc")
            .accessibilityLabel("전역 단축키")
            .accessibilityValue(recording == nil ? shortcut.combo.spoken : "기록 중. 새 조합을 누르세요")
            .accessibilityHint(recording == nil ? "누르면 새 조합을 기록합니다" : "Escape 를 누르면 취소합니다")
            if recording != nil {
                Button("취소") { shortcut.cancelRecording() }
                    .accessibilityLabel("단축키 기록 취소")
            }
            Button("기본값") { shortcut.resetToDefault() }
                .disabled(!shortcut.canEdit || (shortcut.isDefault && shortcut.registeredCombo != nil))
                .help("기본 조합 \(shortcut.configuration.defaultCombo.symbols) 로 되돌립니다 (쓸 수 없으면 지금 조합 유지)")
                .accessibilityLabel("기본값으로 되돌리기")
                .accessibilityHint("기본 조합 \(shortcut.configuration.defaultCombo.spoken)")
        }
        .onChange(of: shortcut.isRecording) { _, now in
            if now {
                monitor.start(shortcut)
                announce("새 단축키를 누르세요. 취소하려면 Escape.")
            } else {
                monitor.stop()
            }
        }
        .onChange(of: shortcut.recording?.rejection) { _, rejection in
            if let rejection { announce("\(rejection.spoken): \(ShortcutText.problem(rejection.problem))") }
        }
        .onChange(of: shortcut.lastEdit) { _, edit in
            if let edit { announce(ShortcutText.edit(edit)) }
        }
        .onDisappear {
            shortcut.cancelRecording()
            monitor.stop()
        }
    }

    private func fieldText(_ recording: GlobalShortcut.Recording?) -> String {
        guard let recording else { return shortcut.combo.symbols }
        let held = (recording.heldFunction ? "fn" : "") + HotKeyCombo.modifierSymbols(recording.heldModifiers)
        return held.isEmpty ? "새 조합을 누르세요…" : "\(held)…"
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// 기록 중 거절 이유 또는 마지막으로 바꾸려 한 결과 한 줄.
private struct ShortcutEditMessage: View {
    let shortcut: GlobalShortcut

    var body: some View {
        if let recording = shortcut.recording {
            if let rejection = recording.rejection {
                TintedLabel(text: "\(rejection.symbols): \(ShortcutText.problem(rejection.problem)). 다른 조합을 누르거나 esc 로 취소하세요.",
                            symbol: "exclamationmark.triangle.fill", tint: Theme.warning)
            } else {
                TintedLabel(text: "새 조합을 누르세요. esc 로 취소합니다. 기록하는 동안에는 단축키로 통역이 시작/정지되지 않습니다.",
                            symbol: "record.circle", tint: Theme.accentText, ink: Theme.textSecondary)
            }
        } else if let edit = shortcut.lastEdit {
            switch edit {
            case .changed:
                TintedLabel(text: ShortcutText.edit(edit), symbol: "checkmark.circle.fill", tint: Theme.success)
            case .rejected:
                TintedLabel(text: ShortcutText.edit(edit), symbol: "exclamationmark.triangle.fill", tint: Theme.warning)
            case .unchanged, .cancelled:
                TintedLabel(text: ShortcutText.edit(edit), symbol: "info.circle", tint: Theme.textSecondary, ink: Theme.textSecondary)
            }
        }
    }
}

/// 전역 단축키 상태 (설정 한 줄).
struct ShortcutStatusLabel: View {
    let status: GlobalShortcut.Status

    var body: some View {
        switch status {
        case .registered(let combo):
            TintedLabel(text: ShortcutText.status(status), symbol: "checkmark.circle.fill", tint: Theme.success)
                .accessibilityLabel("\(combo.spoken) 사용 중")
        case .unavailable(let combo, let problem):
            TintedLabel(text: ShortcutText.status(status), symbol: "exclamationmark.triangle.fill", tint: Theme.warning)
                .accessibilityLabel("\(combo.spoken) 등록하지 못함: \(ShortcutText.problem(problem))")
        case .notInThisProcess:
            TintedLabel(text: ShortcutText.status(status), symbol: "theatermasks", tint: Theme.textSecondary, ink: Theme.textSecondary)
        case .off, .pending:
            Text(ShortcutText.status(status))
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
