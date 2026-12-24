import MajuCore
import SwiftUI

/// 메뉴 막대 창. 메인 창·설정과 같은 컨트롤을 같은 이름으로 씁니다.
/// 시작/정지 → 방향 → (처리 엔진 · 로컬 모델 · Gemini 교정 · 마이크) → 개인정보 한 문장 → 창 열기.
struct MenuBarView: View {
    var dismissPopover: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.isDemo || model.showsSampleNotice {
                Label(model.isDemo ? SampleNotice.demoText(lang) : SampleNotice.sampleText(lang),
                      systemImage: "theatermasks")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .help(model.isDemo ? SampleNotice.demoHelp(lang) : SampleNotice.sampleHelp(lang))
            }
            StartStopButton(placement: .panel)
            if let line = ShortcutText.menuLine(model.shortcut.status, lang: lang) {
                GlobalShortcutLine(line: line, status: model.shortcut.status) {
                    model.settingsTab = .shortcut
                    openSettingsFromMenuBar()
                }
            }
            DirectionPicker(stretch: true)

            VStack(alignment: .leading, spacing: 6) {
                RowGroup {
                    PanelRow(L("처리 엔진", "Engine", lang: lang)) { EnginePicker().labelsHidden().fixedSize() }
                    if model.session.mode == .local {
                        Divider()
                        PanelRow(L("로컬 모델", "Local Model", lang: lang)) {
                            LocalModelPicker().labelsHidden().frame(maxWidth: 190)
                        }
                    }
                    Divider()
                    PanelRow(L("Gemini 교정", "Gemini Correction", lang: lang)) { CorrectionToggle().labelsHidden() }
                    Divider()
                    PanelRow(L("마이크", "Microphone", lang: lang)) { MicrophonePicker().labelsHidden().frame(maxWidth: 190) }
                }
                ScopeStatement(scope: model.scope)
                    .font(.callout)
                    .padding(.horizontal, 4)
            }

            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            VStack(spacing: 0) {
                if let release = model.updater.availableRelease {
                    PanelAction(
                        L("업데이트: \(release.version.displayTag)…",
                          "Update to \(release.version.displayTag)…", lang: lang)
                    ) {
                        NSApp.activate()
                        dismissPopover?()
                        if let open = model.openMainFromMenuBar {
                            open()
                        } else {
                            MainWindow.show(using: openWindow, activateBundle: true)
                        }
                        if case .available = model.updater.state {
                            model.updater.installUpdate(release)
                        }
                    }
                }
                PanelAction(L("메인 창 열기", "Open Main Window", lang: lang)) {
                    NSApp.activate()
                    dismissPopover?()
                    if let open = model.openMainFromMenuBar { open() } else { MainWindow.show(using: openWindow, activateBundle: true) }
                }
                let _ = model.captionsShortcut.layoutRevision
                PanelAction(model.overlayOpen
                            ? L("자막 창 닫기", "Close Caption Window", lang: lang)
                            : L("자막 창 보기", "Show Caption Window", lang: lang),
                            shortcut: ShortcutText.captionsShortcutSymbol(model.captionsShortcut)) {
                    dismissPopover?()
                    if let toggle = model.toggleCaptionsWindow {
                        toggle()
                    } else if model.overlayOpen {
                        dismissWindow(id: WindowID.captions)
                    } else {
                        openWindow(id: WindowID.captions)
                    }
                }
                PanelAction(L("설정…", "Settings…", lang: lang), shortcut: "⌘,") {
                    openSettingsFromMenuBar()
                }
                PanelAction(L("Maju 종료", "Quit Maju", lang: lang), shortcut: "⌘Q") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear { model.refreshModels() }
    }

    private func openSettingsFromMenuBar() {
        NSApp.activate()
        dismissPopover?()
        if let open = model.openSettingsWindow {
            open()
        } else {
            SettingsWindow.show(using: openSettings)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Maju")
                .font(.headline)
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(model.isRunning ? Theme.live : Theme.textSecondary.opacity(0.6))
                    .accessibilityHidden(true)
                Text(SessionStatus.title(model.session.phase, demo: model.isDemo, lang: lang))
            }
            .foregroundStyle(Theme.textSecondary)
        }
    }
}

/// 메뉴 막대 창의 전역 단축키 한 줄(실제 등록된 조합)과 설정 › 단축키로 가는 링크 (조합을 바꾸거나 끄는 곳).
private struct GlobalShortcutLine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    let line: String
    let status: GlobalShortcut.Status
    let openShortcutSettings: () -> Void

    var body: some View {
        let _ = model.shortcut.layoutRevision
        HStack(spacing: 6) {
            TintedLabel(text: line, symbol: status.isUnavailable ? "exclamationmark.triangle.fill" : "keyboard",
                        tint: status.isUnavailable ? Theme.warning : Theme.textSecondary,
                        ink: status.isUnavailable ? Theme.text : Theme.textSecondary)
                .accessibilityLabel(Self.spoken(status, lang: lang) ?? line)
                .help(status.isUnavailable
                      ? L("설정 › 단축키에서 다른 조합을 기록하거나 끌 수 있습니다",
                          "Record a different shortcut or turn it off in Settings › Shortcuts", lang: lang)
                      : L("마주가 실행 중이면 다른 앱을 쓰는 중에도 이 조합으로 시작/정지합니다",
                          "Start or stop interpreting with this shortcut even while using other apps", lang: lang))
            Spacer(minLength: 4)
            Button(L("바꾸기…", "Change…", lang: lang), action: openShortcutSettings)
                .buttonStyle(.link)
                .accessibilityLabel(L("전역 단축키 설정 열기", "Open global shortcut settings", lang: lang))
        }
        .font(.callout)
        .padding(.horizontal, 4)
    }

    private static func spoken(_ s: GlobalShortcut.Status, lang: AppLanguage) -> String? {
        switch s {
        case .registered(let combo):
            lang.t("다른 앱에서도 \(combo.spoken)", "Global shortcut: \(combo.spoken)")
        case .unavailable(let combo, let p):
            lang.t("전역 단축키 \(combo.spoken) 등록하지 못함: \(ShortcutText.problem(p, lang: lang))",
                   "Global shortcut \(combo.spoken) unavailable: \(ShortcutText.problem(p, lang: lang))")
        default: nil
        }
    }
}

extension GlobalShortcut.Status {
    var isUnavailable: Bool { if case .unavailable = self { true } else { false } }
}

/// 묶인 설정 줄 (macOS 설정의 그룹 모양: 연한 채움, 줄 사이 구분선).
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(.horizontal, 10)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 이름은 왼쪽, 컨트롤은 오른쪽.
struct PanelRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            control
        }
        .frame(minHeight: 32)
    }
}

/// 메뉴 항목처럼 보이는 창 열기 동작 (마우스를 올리면 강조, 키보드 초점 가능).
struct PanelAction: View {
    let title: String
    var shortcut: String?
    let action: () -> Void

    init(_ title: String, shortcut: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            PanelActionLabel(title: title, shortcut: shortcut)
        }
        .buttonStyle(PanelActionStyle())
    }
}

struct PanelActionLabel: View {
    let title: String
    var shortcut: String?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let shortcut {
                Text(shortcut)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct PanelActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelActionBody(configuration: configuration)
    }

    private struct PanelActionBody: View {
        let configuration: ButtonStyleConfiguration
        @ViewState private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
                .background {
                    if hovering || configuration.isPressed {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.fill.secondary)
                    }
                }
                .onHover { hovering = $0 }
        }
    }
}
