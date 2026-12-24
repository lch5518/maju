import LocalKit
import MajuCapture
import MajuCore
import MajuEngines
import SwiftUI

/// 설정 탭. 데모는 `--demo-settings-tab=privacy` 처럼 시작 탭을 정할 수 있습니다(검수용).
enum SettingsTab: String, Sendable {
    case general, shortcut, models, packs, gemini, dictionary, privacy
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        // 선택한 탭은 모델에 둡니다: 메뉴 막대 창의 "바꾸기…"가 단축키 탭을 바로 열 수 있도록.
        TabView(selection: Bindable(model).settingsTab) {
            Tab(L("일반", "General", lang: lang), systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab(L("단축키", "Shortcuts", lang: lang), systemImage: "keyboard", value: .shortcut) { ShortcutSettings() }
            Tab(L("로컬 모델", "Local Models", lang: lang), systemImage: "cpu", value: .models) { ModelSettings() }
            Tab(L("언어 팩", "Language Packs", lang: lang), systemImage: "character.bubble", value: .packs) { PackSettings() }
            Tab("Gemini", systemImage: "key", value: .gemini) { KeySettings() }
            Tab(L("이름 사전", "Dictionary", lang: lang), systemImage: "character.book.closed", value: .dictionary) { DictionarySettings() }
            Tab(L("개인정보", "Privacy", lang: lang), systemImage: "hand.raised", value: .privacy) { PrivacySettings() }
        }
        .frame(width: 640, height: 620)
    }
}

// MARK: - 일반

/// 데모에서는 설정 화면의 설치·키 상태가 합성 값임을 밝힙니다 (데모일 때만).
struct DemoSettingsNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        if model.isDemo {
            Section {
                Label(L("화면 미리보기: 설치·키 상태는 합성 값이고, 바꾼 설정은 메모리에만 남습니다.",
                        "UI Preview: install and key states are synthetic, and setting changes stay in memory only.",
                        lang: lang), systemImage: "theatermasks")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @ViewState private var showingScopes = false

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                Picker(L("앱 언어 (Language)", "App Language", lang: lang),
                       selection: Binding(get: { model.appLanguageSetting }, set: { model.appLanguageSetting = $0 })) {
                    ForEach(AppLanguageSetting.allCases) { option in
                        Text(option.label(in: lang)).tag(option)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text(L("언어", "Language", lang: lang))
            } footer: {
                Text(L("바꾸면 앱을 다시 시작하지 않아도 모든 창에 바로 적용됩니다. 기본값은 macOS 언어 설정을 따릅니다.",
                       "Changes apply immediately to all windows without restarting. By default, Maju follows your macOS language setting.",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                LabeledContent(L("통역 언어", "Languages", lang: lang)) {
                    HStack(spacing: 6) {
                        LanguageDropdown(selected: model.languagePair.first,
                                         roleLabel: L("첫 번째 언어", "First language", lang: lang)) {
                            model.setFirstLanguage($0)
                        }
                        Button {
                            model.swapLanguages()
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                        }
                        .buttonStyle(.borderless)
                        .help(L("언어 자리 바꾸기", "Swap languages", lang: lang))
                        .accessibilityLabel(L("언어 자리 바꾸기", "Swap languages", lang: lang))
                        LanguageDropdown(selected: model.languagePair.second,
                                         roleLabel: L("두 번째 언어", "Second language", lang: lang)) {
                            model.setSecondLanguage($0)
                        }
                    }
                }
                Picker(L("방향", "Direction", lang: lang),
                       selection: Binding(get: { model.session.direction }, set: { model.setDirection($0) })) {
                    ForEach(Direction.allCases) { d in
                        Text(DirectionChoice.title(d, lang: lang, pair: model.languagePair)).tag(d)
                    }
                }
                .pickerStyle(.menu)
                EnginePicker()
                CorrectionToggle()
                LabeledContent {
                    Button {
                        showingScopes.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .help(L("네 가지 네트워크 범위 비교", "Compare the four network scopes", lang: lang))
                    .accessibilityLabel(L("네 가지 네트워크 범위 비교", "Compare the four network scopes", lang: lang))
                    .popover(isPresented: $showingScopes, arrowEdge: .trailing) {
                        ScopeComparison(current: model.scope)
                    }
                } label: {
                    Text(L("네트워크 범위", "Network Scope", lang: lang))
                    Text(ScopeText.line(model.scope, lang: lang))
                }
            } header: {
                Text(L("통역", "Interpretation", lang: lang))
            } footer: {
                Text(L("현재 \(model.supportedLanguages.count)개 언어를 지원합니다 (Whisper·Gemini Live 25개, Cohere 13개). 언어·방향·처리 엔진·Gemini 교정·마이크는 서로 독립된 선택입니다.",
                       "\(model.supportedLanguages.count) languages available with the active engine (25 for Whisper & Gemini Live, 13 for Cohere). Languages, direction, engine, Gemini correction, and microphone are independent choices.",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                MicrophonePicker()
                if let route = model.microphoneRoute {
                    LabeledContent(L("입력 경로", "Input Route", lang: lang), value: route)
                }
            } header: {
                Text(L("입력", "Input", lang: lang))
            } footer: {
                Text(L("선택한 장치 하나의 소리를 16 kHz 모노로 바꿔 현재 엔진에 보냅니다. 장치가 분리되면 기본 마이크로 다시 연결합니다.",
                       "Converts audio from the selected device to 16 kHz mono for the active engine. Reconnects to the default microphone if disconnected.",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                ScaleRow(title: L("메인 창", "Main Window", lang: lang),
                         value: Binding(get: { model.captionScale }, set: { model.captionScale = AppModel.clampScale($0) }),
                         shortcut: "⌘+ / ⌘− / ⌘0")
                ScaleRow(title: L("자막 창", "Caption Window", lang: lang),
                         value: Binding(get: { model.overlayScale }, set: { model.overlayScale = AppModel.clampScale($0) }),
                         shortcut: "⌥⌘+ / ⌥⌘−")
            } header: {
                Text(L("자막 글자 크기", "Caption Text Size", lang: lang))
            } footer: {
                let captionsKey = ShortcutText.captionsShortcutSymbol(model.captionsShortcut) ?? HotKeyCombo.defaultCaptions.symbols
                Text(L("메인 창 자막은 창 너비에 맞춰 커지고 여기서 정한 배율을 곱합니다. 자막 창은 늘 다른 창 위에 뜹니다 (\(captionsKey)).",
                       "Main window captions scale with window width multiplied by this factor. The caption window always floats above other windows (\(captionsKey)).",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            OverlayTransparencySection()
            UpdateSettingsSection()
        }
        .formStyle(.grouped)
    }
}

/// 소프트웨어 업데이트 설정: 현재 버전, 원클릭 업데이트, 자동 확인 토글.
private struct UpdateSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        let updater = model.updater
        Section {
            LabeledContent(L("현재 버전", "Current Version", lang: lang)) {
                Text("\(updater.currentVersion.displayTag) (\(updater.currentBuild))")
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            LabeledContent(L("상태", "Status", lang: lang)) {
                statusView(updater)
            }
            Toggle(L("자동으로 업데이트 확인", "Automatically check for updates", lang: lang),
                   isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.automaticallyChecksForUpdates = $0 }
                   ))
        } header: {
            Text(L("소프트웨어 업데이트", "Software Update", lang: lang))
        } footer: {
            Text(footerText(for: updater.capability))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func statusView(_ updater: AppUpdater) -> some View {
        switch updater.state {
        case .idle:
            Button(L("업데이트 확인", "Check for Updates", lang: lang)) {
                updater.checkForUpdates(userInitiated: true)
            }
            .disabled(model.isDemo)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L("확인 중…", "Checking…", lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
        case .upToDate:
            HStack(spacing: 8) {
                Label(L("최신 버전입니다", "Up to date", lang: lang), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                Button(L("다시 확인", "Check Again", lang: lang)) {
                    updater.checkForUpdates(userInitiated: true)
                }
                .disabled(model.isDemo)
            }
        case .available(let release):
            HStack(spacing: 6) {
                Text(L("\(release.version.displayTag) 사용 가능", "\(release.version.displayTag) available", lang: lang))
                    .foregroundStyle(Theme.accentText)
                Button(installButtonTitle(for: updater.capability)) {
                    updater.installUpdate(release)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isDemo)
                Button(L("노트", "Notes", lang: lang)) {
                    updater.openReleasePage(release)
                }
                .disabled(model.isDemo)
            }
        case .downloading(_, let progress):
            HStack(spacing: 8) {
                if let fraction = progress.fraction {
                    ProgressView(value: fraction).frame(width: 90)
                } else {
                    ProgressView().controlSize(.small)
                }
                if let percent = progress.percent {
                    Text("\(percent)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                Button(L("취소", "Cancel", lang: lang)) { updater.cancel() }
            }
        case .verifying:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L("서명 확인 중…", "Verifying signature…", lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L("설치 및 재시작 중…", "Installing & relaunching…", lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
        case .openedVerifiedDMG(let release):
            HStack(spacing: 8) {
                Label(L("\(release.version.displayTag) DMG 열림", "Opened \(release.version.displayTag) DMG", lang: lang),
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                Button(L("다시 확인", "Check Again", lang: lang)) {
                    updater.checkForUpdates(userInitiated: true)
                }
                .disabled(model.isDemo)
            }
        case .failed(let message, let release):
            HStack(spacing: 6) {
                Text(message)
                    .foregroundStyle(Theme.danger)
                    .lineLimit(1)
                    .help(message)
                Button(L("다시 시도", "Retry", lang: lang)) {
                    if let release {
                        updater.installUpdate(release)
                    } else {
                        updater.checkForUpdates(userInitiated: true)
                    }
                }
                .disabled(model.isDemo)
            }
        }
    }

    private func installButtonTitle(for capability: AppUpdater.InstallCapability) -> String {
        switch capability {
        case .automatic:
            L("업데이트 후 재시작", "Update & Relaunch", lang: lang)
        case .openVerifiedDMG:
            L("내려받고 열기", "Download & Open", lang: lang)
        case .manualOnly:
            L("GitHub에서 받기", "Download", lang: lang)
        }
    }

    private func footerText(for capability: AppUpdater.InstallCapability) -> String {
        let base = L("GitHub Releases(api.github.com)에서 하루 한 번 새 버전만 확인합니다. 음성·자막·개인정보는 전송하지 않으며, 설치 전 SHA-256과 Apple Developer ID 서명을 검증합니다.",
                     "Checks GitHub Releases (api.github.com) at most once a day for new versions only. No audio, captions, or personal data is sent; downloads are verified with SHA-256 and Apple Developer ID signature before installing.",
                     lang: lang)
        switch capability {
        case .automatic:
            return base
        case .openVerifiedDMG(_, let reason):
            let extra = switch reason {
            case .mountedVolume, .appTranslocation:
                L(" Maju.app을 응용 프로그램 폴더로 옮겨 실행하면 클릭 한 번으로 자동 교체·재시작됩니다.",
                  " Move Maju.app to Applications to enable one-click automatic replacement and relaunch.", lang: lang)
            case .notWritable:
                L(" 현재 앱 위치에 쓰기 권한이 없어 검증된 DMG를 열어 설치하도록 안내합니다.",
                  " The current app location is read-only, so Maju opens the verified DMG for installation.", lang: lang)
            }
            return base + extra
        case .manualOnly:
            return base + L(" 개발용(미서명) 빌드에서는 GitHub 릴리스 페이지로 안내합니다.",
                            " Development (non-Developer ID) builds open the GitHub Releases page.", lang: lang)
        }
    }
}

/// 자막 창 배경 투명도. 높을수록 자막 창 뒤가 맑게 비칩니다(흐림 층만 옅어지고 글자·버튼 색은 그대로).
/// 열려 있는 자막 창에 바로 적용되고 저장됩니다. 손쉬운 사용 설정이 켜져 있으면 그 설정이 우선합니다.
private struct OverlayTransparencySection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let value = Binding(get: { model.overlayTransparency },
                            set: { model.overlayTransparency = OverlayBackground.clamp($0) })
        let percent = OverlayBackground.percent(value.wrappedValue)
        Section {
            LabeledContent(L("자막 창 배경 투명도", "Overlay Background Transparency", lang: lang)) {
                HStack(spacing: 10) {
                    Slider(value: value, in: OverlayBackground.range, step: OverlayBackground.step)
                        .frame(width: 180)
                        .accessibilityLabel(L("자막 창 배경 투명도", "Overlay background transparency", lang: lang))
                        .accessibilityValue(percent)
                    Text(percent)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 44, alignment: .trailing)
                        .accessibilityHidden(true)
                    Button(L("기본", "Reset", lang: lang)) { value.wrappedValue = OverlayBackground.defaultTransparency }
                        .disabled(value.wrappedValue == OverlayBackground.defaultTransparency)
                        .accessibilityLabel(L("자막 창 배경 투명도 기본값", "Reset overlay background transparency", lang: lang))
                }
                .disabled(reduceTransparency)
            }
        } header: {
            Text(L("자막 창", "Caption Window", lang: lang))
        } footer: {
            Text(footer)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var footer: String {
        if reduceTransparency {
            return L("투명도 줄이기가 켜져 있어 자막 창은 불투명한 바탕을 씁니다.",
                     "Reduce Transparency is enabled, so the caption window uses an opaque background.", lang: lang)
        }
        let base = L("높을수록 자막 창 뒤가 더 맑게 비칩니다. 글자와 버튼은 그대로 진하게 보입니다.",
                     "Higher values make the background clearer. Text and controls remain fully opaque.", lang: lang)
        guard contrast == .increased else { return base }
        return base + " " + L("대비 높이기가 켜져 있어 바탕을 최소 \(Int(OverlayBackground.increasedContrastDimming * 100))% 어둡게 합니다.",
                              "Increase Contrast is enabled, keeping at least \(Int(OverlayBackground.increasedContrastDimming * 100))% background dimming.",
                              lang: lang)
    }
}

private struct ScaleRow: View {
    let title: String
    @Binding var value: Double
    let shortcut: String
    @Environment(\.appLanguage) private var lang

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: AppModel.scaleRange, step: AppModel.scaleStep)
                    .frame(width: 180)
                    .accessibilityLabel(L("\(title) 글자 크기", "\(title) text size", lang: lang))
                    .accessibilityValue("\(Int((value * 100).rounded()))%")
                Text("\(Int((value * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, alignment: .trailing)
                Button(L("기본", "Reset", lang: lang)) { value = 1 }
                    .disabled(value == 1)
            }
        }
        .help(shortcut)
    }
}

// MARK: - 로컬 모델

private struct ModelSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                Picker(L("사용할 모델", "Active Model", lang: lang),
                       selection: Binding(get: { model.localModel }, set: { model.localModel = $0 })) {
                    ForEach(LocalModel.allCases, id: \.self) { m in
                        let info = LocalModelInfo(m)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.title(in: lang)).fontWeight(.medium)
                            Text(info.detail(in: lang)).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        .tag(m)
                        .accessibilityElement(children: .combine)
                    }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text(L("음성 인식 모델 (이 Mac에서 처리)", "Speech Recognition Model (On This Mac)", lang: lang))
            } footer: {
                Text(L("통역 중 모델을 바꾸면 이전 모델을 정리하고 선택한 모델로 자동으로 다시 시작합니다. Whisper는 25개 언어, Cohere는 13개 언어의 온디바이스 통역을 지원합니다(Cohere의 그리스어는 Apple 번역 미지원). 2B는 매개변수 수이며 내려받는 파일은 4.26 GB입니다.",
                       "Switching models while interpreting automatically unloads the previous model and restarts with the selected one. Whisper supports 25 languages and Cohere supports 13 languages for on-device translation (Greek is not supported by Apple Translation). 2B is the parameter count; the download size is 4.26 GB.",
                       lang: lang))
            }
            Section(L("설치", "Downloads", lang: lang)) {
                ForEach(LocalModel.allCases, id: \.self) { m in
                    LabeledContent {
                        ModelInstallButton(model: m)
                    } label: {
                        Text(LocalModelInfo(m).title(in: lang))
                        Text(LocalModelInfo(m).runtime)
                    }
                }
            }
            Section(L("저장 위치", "Storage", lang: lang)) {
                LabeledContent(L("모델 폴더", "Models Folder", lang: lang)) {
                    Text("~/Library/Application Support/Maju/Models")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Button(L("Finder에서 보기", "Show in Finder", lang: lang)) { model.revealModels() }
                    .disabled(model.isDemo)
                Text(L("모델 파일은 처음 한 번만 고정된 판에서 내려받고 SHA-256으로 확인합니다. 설치한 뒤의 인식은 모두 이 Mac에서 이뤄지며 인터넷이 필요 없습니다. 측정 결과는 docs/LOCAL.md 와 docs/COHERE.md 를 참고하세요.",
                       "Model files are downloaded once from pinned releases and verified with SHA-256. Once installed, all recognition runs on this Mac with no internet needed. See docs/LOCAL.md and docs/COHERE.md for benchmarks.",
                       lang: lang))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshModels() }
    }
}

// MARK: - 언어 팩

private struct PackSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        let pair = model.languagePair
        let firstName = Lang.displayName(pair.first, lang: lang)
        let secondName = Lang.displayName(pair.second, lang: lang)
        Form {
            DemoSettingsNote()
            Section {
                LabeledContent("\(firstName) → \(secondName)") { packLabel(model.packForward) }
                LabeledContent("\(secondName) → \(firstName)") { packLabel(model.packReverse) }
                HStack {
                    PackDownloadButton()
                    Spacer()
                    Button(L("상태 새로고침", "Refresh Status", lang: lang)) { Task { await model.refreshPacks() } }
                        .disabled(model.isDemo)
                }
            } header: {
                Text(L("Apple 번역 언어 팩", "Apple Translation Language Packs", lang: lang))
            } footer: {
                Text(L("현재 선택한 언어 쌍(\(firstName) ↔ \(secondName))의 온디바이스 번역 언어 팩 상태입니다. 처리 엔진이 로컬일 때의 번역과 Gemini 교정 뒤 재번역은 이 Mac의 Apple 번역으로 이뤄집니다.",
                       "On-device translation pack status for the selected language pair (\(firstName) ↔ \(secondName)). Translation in Local mode and retranslation after Gemini corrections run on this Mac via Apple Translation.",
                       lang: lang))
            }
        }
        .formStyle(.grouped)
        .task(id: pair) { await model.refreshPacks() }
    }

    private func packLabel(_ s: PackState) -> some View {
        Label(s.label(in: lang), systemImage: s.isInstalled ? "checkmark.circle.fill" : (s == .checking ? "clock" : "arrow.down.circle"))
            .foregroundStyle(s.isInstalled ? Theme.success : (s == .unsupported ? Theme.danger : Theme.warning))
    }
}

// MARK: - Gemini 키

private struct KeySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @ViewState private var draft = ""
    @ViewState private var status: StatusMessage?

    private enum StatusMessage {
        case saved, deleted, error(String)
        func text(in lang: AppLanguage) -> String {
            switch self {
            case .saved: lang.t("저장했습니다.", "Saved.")
            case .deleted: lang.t("삭제했습니다.", "Deleted.")
            case .error(let m): m
            }
        }
    }

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                LabeledContent(L("상태", "Status", lang: lang)) {
                    if model.isDemo {
                        Label(model.hasKey
                              ? L("데모: 키가 있는 것으로 가정 (Keychain 읽지 않음)", "Demo: simulating saved key (Keychain not accessed)", lang: lang)
                              : L("데모: 키 없음으로 가정", "Demo: simulating no key", lang: lang),
                              systemImage: "theatermasks")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Label(model.hasKey
                              ? L("Keychain에 저장됨", "Saved in Keychain", lang: lang)
                              : L("저장된 키 없음", "No Key Saved", lang: lang),
                              systemImage: model.hasKey ? "checkmark.seal.fill" : "key.slash")
                            .foregroundStyle(model.hasKey ? Theme.success : Theme.textSecondary)
                    }
                }
                // Return 으로는 저장하지 않습니다 (다른 곳에 치려던 글자가 실수로 키로 저장되지 않도록).
                SecureField(L("새 API 키", "New API Key", lang: lang), text: $draft)
                    .disabled(model.isDemo)
                HStack {
                    Button(L("Keychain에 저장", "Save to Keychain", lang: lang), action: save)
                        .disabled(model.isDemo || draft.trimmingCharacters(in: .whitespaces).count < 20)
                        .help(L("버튼을 눌러야만 저장됩니다 (Return 으로는 저장하지 않음)",
                                "Only saved when you click this button (pressing Return will not save)", lang: lang))
                    Button(L("삭제", "Delete", lang: lang), role: .destructive) {
                        do { try model.deleteKey(); status = .deleted }
                        catch { status = .error(error.localizedDescription) }
                    }
                    .disabled(model.isDemo || !model.hasKey)
                    Spacer()
                    Link(L("Google AI Studio 에서 키 발급", "Get a Key in Google AI Studio", lang: lang),
                         destination: URL(string: "https://aistudio.google.com/apikey")!)
                }
                if let status { Text(status.text(in: lang)).font(.caption).foregroundStyle(Theme.textSecondary) }
            } header: {
                Text(L("Gemini API 키", "Gemini API Key", lang: lang))
            } footer: {
                Text(L("키는 이 Mac의 로그인 키체인에만 저장되며 화면·로그에 다시 표시하지 않습니다. Gemini Live와 Gemini 교정에만 쓰이고, 완전 로컬은 키 없이 동작합니다.",
                       "Your key is stored only in this Mac's login Keychain and is never shown again or logged. Used only for Gemini Live and Gemini Correction; Fully Local requires no key.",
                       lang: lang))
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        do {
            try model.saveKey(draft)
            draft = ""
            status = .saved
        } catch {
            status = .error(error.localizedDescription)
        }
    }
}

// MARK: - 이름 사전

private struct DictionarySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @ViewState private var selection: DictionaryEntry.ID?
    @ViewState private var probe = ""

    var body: some View {
        let activeCount = model.dictionary.filter(\.isUsable).count
        VStack(alignment: .leading, spacing: 10) {
            Text(L("짧은 이름·용어를 표준형과 자주 틀리는 변형으로 등록합니다. Gemini 교정이 켜져 있으면, 최종 원문에 변형이 보일 때 그 후보만 Gemini에 물어 채택될 때만 해당 부분을 바꿉니다.",
                   "Register short names and terms with their canonical form and common misrecognitions. When Gemini Correction is enabled, matching candidates are checked with Gemini and replaced only when confirmed.",
                   lang: lang))
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Table(of: Binding<DictionaryEntry>.self, selection: $selection) {
                TableColumn(L("표준형", "Canonical", lang: lang)) { $entry in
                    TextField(L("예: Kubernetes", "e.g. Kubernetes", lang: lang), text: $entry.canonical)
                }
                .width(min: 120, ideal: 160)
                TableColumn(L("변형 (쉼표로 구분)", "Variants (comma-separated)", lang: lang)) { $entry in
                    TextField(L("예: 쿠버네티스, 큐버네티스", "e.g. Cubernetis, 쿠버네티스", lang: lang), text: Binding(
                        get: { entry.variants.joined(separator: ", ") },
                        set: { entry.variants = $0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } }
                    ))
                }
            } rows: {
                ForEach(Bindable(model).dictionary) { $entry in
                    TableRow($entry)
                }
            }
            .frame(minHeight: 220)
            HStack {
                Button {
                    let e = DictionaryEntry(canonical: "", variants: [])
                    model.dictionary.append(e)
                    selection = e.id
                } label: { Label(L("추가", "Add", lang: lang), systemImage: "plus") }
                Button(role: .destructive) {
                    model.dictionary.removeAll { $0.id == selection }
                    selection = nil
                } label: { Label(L("삭제", "Remove", lang: lang), systemImage: "minus") }
                .disabled(selection == nil)
                Spacer()
                Text(L("\(activeCount)개 사용 중", "\(activeCount) active", lang: lang))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Divider()
            Text(L("일치 미리보기 (이 Mac에서만 계산, 전송 없음)", "Match Preview (computed locally, nothing sent)", lang: lang))
                .font(.caption.weight(.medium))
            TextField(L("문장을 입력해 어떤 부분이 교정 후보가 되는지 확인", "Type a sentence to preview correction candidates", lang: lang),
                      text: $probe)
            let groups = DictionaryMatcher.groups(in: probe, entries: model.dictionary)
            if !probe.isEmpty {
                if groups.isEmpty {
                    Text(L("후보 없음 — Gemini로 아무것도 보내지 않습니다.", "No matches — nothing will be sent to Gemini.", lang: lang))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                        Text(L("“\(g.original)” \(g.ranges.count)곳 → 후보: \(g.candidates.joined(separator: ", "))",
                               "“\(g.original)” (\(g.ranges.count)×) → candidates: \(g.candidates.joined(separator: ", "))",
                               lang: lang))
                            .font(.caption)
                    }
                    Text(L("전송될 문맥 예: \(DictionaryMatcher.boundedContext(source: probe, focus: groups[0].ranges.first))",
                           "Context snippet sent: \(DictionaryMatcher.boundedContext(source: probe, focus: groups[0].ranges.first))",
                           lang: lang))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(20)
    }
}

// MARK: - 개인정보

private struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Form {
            Section {
                ForEach(NetworkScope.allCases) { s in
                    ScopeRow(scope: s, current: model.scope, showsSent: true)
                        .padding(.vertical, 2)
                }
            } header: {
                Text(L("네트워크 범위", "Network Scope", lang: lang))
            } footer: {
                Text(L("체크 표시가 현재 범위입니다. 일반 탭의 처리 엔진과 Gemini 교정으로 바꿉니다.",
                       "The checkmark shows your active scope. Change it using Engine and Gemini Correction in the General tab.",
                       lang: lang))
                    .foregroundStyle(Theme.textSecondary)
            }
            Section(L("저장하지 않는 것", "Never Saved", lang: lang)) {
                Label(L("대화 기록(원문·번역)은 메모리에만 있고 파일로 저장하지 않습니다",
                        "Transcripts and translations stay in memory only and are never saved to disk", lang: lang),
                      systemImage: "doc.badge.ellipsis")
                Label(L("오디오 파일을 만들지 않습니다", "No audio files are recorded or written", lang: lang),
                      systemImage: "waveform.slash")
                Label(L("인식·번역 내용을 로그로 남기지 않습니다", "Recognized or translated text is never logged", lang: lang),
                      systemImage: "text.page.slash")
                Label(L("화자 구분이나 음성 출력(스피커 재생)을 하지 않습니다",
                        "No speaker diarization or spoken audio output", lang: lang),
                      systemImage: "speaker.slash")
            }
            Section(L("저장하는 것", "Stored Locally", lang: lang)) {
                Label(L("설정(앱 언어, 처리 엔진, 방향, 마이크, 모델 선택, 자막 글자 크기, 자막 창 배경 투명도, 전역 단축키 조합과 켜기/끄기)과 이름 사전 — 사용자 기본값",
                        "Settings (app language, engine, direction, microphone, model choice, caption sizes, overlay transparency, global shortcut) and Name Dictionary — User Defaults",
                        lang: lang),
                      systemImage: "gearshape")
                Label(L("Gemini API 키 — 로그인 Keychain", "Gemini API key — login Keychain", lang: lang),
                      systemImage: "key")
                Label(L("음성 인식 모델 파일(Whisper·Cohere) — ~/Library/Application Support/Maju/Models",
                        "Speech recognition models (Whisper & Cohere) — ~/Library/Application Support/Maju/Models", lang: lang),
                      systemImage: "cpu")
            }
            Section(L("소프트웨어 업데이트", "Software Updates", lang: lang)) {
                Label(L("자동 업데이트 확인이 켜져 있으면 GitHub Releases(api.github.com)에서 최신 버전 번호만 하루 한 번 조회합니다. 일반 탭에서 끌 수 있습니다.",
                        "When automatic update checks are enabled, Maju queries GitHub Releases (api.github.com) once a day for the latest version only. You can turn this off in General.",
                        lang: lang),
                      systemImage: "arrow.down.circle")
            }
        }
        .formStyle(.grouped)
    }
}
