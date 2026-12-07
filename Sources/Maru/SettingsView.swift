import LocalKit
import MaruCapture
import MaruCore
import MaruEngines
import SwiftUI

/// 설정 탭. 데모는 `--demo-settings-tab=privacy` 처럼 시작 탭을 정할 수 있습니다(검수용).
enum SettingsTab: String, Sendable {
    case general, shortcut, models, packs, gemini, dictionary, privacy
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // 선택한 탭은 모델에 둡니다: 메뉴 막대 창의 "설정…"이 단축키 탭을 바로 열 수 있도록.
        TabView(selection: Bindable(model).settingsTab) {
            Tab("일반", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("단축키", systemImage: "keyboard", value: .shortcut) { ShortcutSettings() }
            Tab("로컬 모델", systemImage: "cpu", value: .models) { ModelSettings() }
            Tab("언어 팩", systemImage: "character.bubble", value: .packs) { PackSettings() }
            Tab("Gemini", systemImage: "key", value: .gemini) { KeySettings() }
            Tab("이름 사전", systemImage: "character.book.closed", value: .dictionary) { DictionarySettings() }
            Tab("개인정보", systemImage: "hand.raised", value: .privacy) { PrivacySettings() }
        }
        .frame(width: 640, height: 580)
    }
}

// MARK: - 일반

/// 데모에서는 설정 화면의 설치·키 상태가 합성 값임을 밝힙니다 (데모일 때만).
private struct DemoSettingsNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isDemo {
            Section {
                Label("화면 미리보기: 설치·키 상태는 합성 값이고, 바꾼 설정은 메모리에만 남습니다.", systemImage: "theatermasks")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @ViewState private var showingScopes = false

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                LabeledContent("방향") { DirectionPicker() }
                EnginePicker()
                CorrectionToggle()
                LabeledContent {
                    Button {
                        showingScopes.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("네 가지 네트워크 범위 비교")
                    .accessibilityLabel("네 가지 네트워크 범위 비교")
                    .popover(isPresented: $showingScopes, arrowEdge: .trailing) {
                        ScopeComparison(current: model.scope)
                    }
                } label: {
                    Text("네트워크 범위")
                    Text(ScopeText.line(model.scope))
                }
            } header: {
                Text("통역")
            } footer: {
                Text("방향, 처리 엔진, Gemini 교정, 마이크는 서로 독립된 선택입니다. 네트워크 범위는 처리 엔진과 Gemini 교정의 조합으로 정해집니다.")
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                MicrophonePicker()
                if let route = model.microphoneRoute {
                    LabeledContent("입력 경로", value: route)
                }
            } header: {
                Text("입력")
            } footer: {
                Text("선택한 장치 하나의 소리를 16 kHz 모노로 바꿔 현재 엔진에 보냅니다. 장치가 분리되면 기본 마이크로 다시 연결합니다.")
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                ScaleRow(title: "메인 창", value: Binding(get: { model.captionScale }, set: { model.captionScale = AppModel.clampScale($0) }),
                         shortcut: "⌘+ / ⌘− / ⌘0")
                ScaleRow(title: "자막 창", value: Binding(get: { model.overlayScale }, set: { model.overlayScale = AppModel.clampScale($0) }),
                         shortcut: "⌥⌘+ / ⌥⌘−")
            } header: {
                Text("자막 글자 크기")
            } footer: {
                Text("메인 창 자막은 창 너비에 맞춰 커지고 여기서 정한 배율을 곱합니다. 자막 창은 늘 다른 창 위에 뜹니다 (⇧⌘K).")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 단축키

/// 다른 앱을 쓰는 중에도 시작/정지하는 전역 단축키: 켜고 끄기, 조합 고르기, 실제 등록 상태.
private struct ShortcutSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shortcut = model.shortcut
        Form {
            DemoSettingsNote()
            Section {
                Toggle("다른 앱에서도 단축키로 시작/정지", isOn: Binding(get: { shortcut.enabled }, set: { shortcut.setEnabled($0) }))
                    .accessibilityLabel("다른 앱에서도 단축키로 시작/정지")
                    .disabled(shortcut.status == .notInThisProcess)
                Picker("단축키", selection: Binding(get: { shortcut.choice }, set: { shortcut.setChoice($0) })) {
                    if let first = shortcut.candidates.first {
                        Text("자동 (\(first.symbols) 먼저, 쓸 수 없으면 다음 조합)").tag(GlobalShortcut.Choice.automatic)
                    }
                    Divider()
                    ForEach(shortcut.candidates) { combo in
                        Text(combo.symbols)
                            .accessibilityLabel(combo.spoken)
                            .tag(GlobalShortcut.Choice.fixed(combo.id))
                    }
                }
                .disabled(!shortcut.enabled || shortcut.status == .notInThisProcess)
                LabeledContent("상태") {
                    HStack(spacing: 8) {
                        ShortcutStatusLabel(status: shortcut.status)
                        if shortcut.canRetry {
                            Button("다시 확인") { shortcut.retry() }
                                .help("다른 앱이 조합을 놓았거나 macOS 단축키를 바꿨다면 첫 조합부터 다시 등록합니다")
                        }
                    }
                }
                ForEach(Self.skips(shortcut.status), id: \.combo) { skip in
                    LabeledContent(skip.combo.symbols, value: ShortcutText.reason(skip.reason))
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityLabel("\(skip.combo.spoken): \(ShortcutText.reason(skip.reason))")
                }
            } header: {
                Text("다른 앱에서 시작/정지")
            } footer: {
                Text("마루가 실행 중이면(창을 모두 닫아도 메뉴 막대에 있으면) 다른 앱이 앞에 있어도 이 조합으로 연속 통역을 시작/정지합니다. 마루를 앞으로 가져오지 않으며 추가 권한이 필요 없습니다. 시작 중·정지 중에 누른 것은 무시합니다.")
                    .foregroundStyle(Theme.textSecondary)
            }
            Section {
                Label("macOS 키보드 단축키에 켜져 있는 조합과 다른 앱이 독점 등록한 조합은 건너뜁니다.", systemImage: "checkmark.shield")
                Label("다른 앱 안에서만 쓰는 단축키, 독점하지 않고 등록한 단축키, 키 재배치 도구(Karabiner 등)의 조합은 macOS가 알려 주지 않습니다. 누를 때 다른 앱도 반응하면 다른 조합을 고르거나 끄세요.", systemImage: "questionmark.circle")
            } header: {
                Text("겹치는 단축키")
            }
            Section("마루 안에서") {
                LabeledContent("통역 시작/정지", value: "⌘↩")
            }
        }
        .formStyle(.grouped)
    }

    private static func skips(_ status: GlobalShortcut.Status) -> [GlobalShortcut.Skip] {
        switch status {
        case .registered(_, let skipped): skipped
        case .unavailable(let skipped): skipped
        default: []
        }
    }
}

/// 전역 단축키 상태 (설정 한 줄).
struct ShortcutStatusLabel: View {
    let status: GlobalShortcut.Status

    var body: some View {
        switch status {
        case .registered(let combo, _):
            Label(ShortcutText.status(status), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
                .accessibilityLabel("\(combo.spoken) 사용 중")
        case .unavailable:
            Label(ShortcutText.status(status), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
        case .notInThisProcess:
            Label(ShortcutText.status(status), systemImage: "theatermasks")
                .foregroundStyle(Theme.textSecondary)
        case .off, .pending:
            Text(ShortcutText.status(status))
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

private struct ScaleRow: View {
    let title: String
    @Binding var value: Double
    let shortcut: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: AppModel.scaleRange, step: AppModel.scaleStep)
                    .frame(width: 180)
                    .accessibilityLabel("\(title) 글자 크기")
                    .accessibilityValue("\(Int((value * 100).rounded()))%")
                Text("\(Int((value * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, alignment: .trailing)
                Button("기본") { value = 1 }
                    .disabled(value == 1)
            }
        }
        .help(shortcut)
    }
}

// MARK: - 로컬 모델

private struct ModelSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                Picker("사용할 모델", selection: Binding(get: { model.localModel }, set: { model.localModel = $0 })) {
                    ForEach(LocalModel.allCases, id: \.self) { m in
                        let info = LocalModelInfo(m)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.title).fontWeight(.medium)
                            Text(info.detail).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        .tag(m)
                    }
                }
                .pickerStyle(.radioGroup)
                ForEach(LocalModel.allCases, id: \.self) { m in
                    LabeledContent(LocalModelInfo(m).title) { ModelInstallButton(model: m) }
                }
            } header: {
                Text("Whisper 모델 (로컬 인식)")
            } footer: {
                Text("선택한 모델은 다음 시작부터 사용됩니다. 실행 중이면 정지 후 다시 시작하세요.")
            }
            Section("저장 위치") {
                LabeledContent("모델 폴더") {
                    Text("~/Library/Application Support/Maru/Models")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Button("Finder에서 보기") { model.revealModels() }
                    .disabled(model.isDemo)
                Text("모델 파일은 처음 한 번만 내려받으며, 이후 인식은 모두 이 Mac에서 이뤄집니다. 성능 측정 결과는 docs/LOCAL.md 를 참고하세요.")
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

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                LabeledContent("영어 → 한국어") { packLabel(model.packEnKo) }
                LabeledContent("한국어 → 영어") { packLabel(model.packKoEn) }
                HStack {
                    PackDownloadButton()
                    Spacer()
                    Button("상태 새로고침") { Task { await model.refreshPacks() } }
                        .disabled(model.isDemo)
                }
            } header: {
                Text("Apple 번역 언어 팩")
            } footer: {
                Text("처리 엔진이 로컬일 때의 번역과 Gemini 교정 뒤 재번역은 이 Mac의 Apple 번역으로 이뤄집니다. 내려받기는 macOS 시스템 창에서 진행되며, 상태는 실제 시스템 값을 그대로 보여 줍니다.")
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshPacks() }
    }

    private func packLabel(_ s: PackState) -> some View {
        Label(s.label, systemImage: s.isInstalled ? "checkmark.circle.fill" : (s == .checking ? "clock" : "arrow.down.circle"))
            .foregroundStyle(s.isInstalled ? Theme.success : (s == .unsupported ? Theme.danger : Theme.warning))
    }
}

// MARK: - Gemini 키

private struct KeySettings: View {
    @Environment(AppModel.self) private var model
    @ViewState private var draft = ""
    @ViewState private var message: String?

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                LabeledContent("상태") {
                    if model.isDemo {
                        Label(model.hasKey ? "데모: 키가 있는 것으로 가정 (Keychain 읽지 않음)" : "데모: 키 없음으로 가정",
                              systemImage: "theatermasks")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Label(model.hasKey ? "Keychain에 저장됨" : "저장된 키 없음",
                              systemImage: model.hasKey ? "checkmark.seal.fill" : "key.slash")
                            .foregroundStyle(model.hasKey ? Theme.success : Theme.textSecondary)
                    }
                }
                // Return 으로는 저장하지 않습니다 (다른 곳에 치려던 글자가 실수로 키로 저장되지 않도록).
                SecureField("새 API 키", text: $draft)
                    .disabled(model.isDemo)
                HStack {
                    Button("Keychain에 저장", action: save)
                        .disabled(model.isDemo || draft.trimmingCharacters(in: .whitespaces).count < 20)
                        .help("버튼을 눌러야만 저장됩니다 (Return 으로는 저장하지 않음)")
                    Button("삭제", role: .destructive) {
                        do { try model.deleteKey(); message = "삭제했습니다." }
                        catch { message = error.localizedDescription }
                    }
                    .disabled(model.isDemo || !model.hasKey)
                    Spacer()
                    Link("Google AI Studio 에서 키 발급", destination: URL(string: "https://aistudio.google.com/apikey")!)
                }
                if let message { Text(message).font(.caption).foregroundStyle(Theme.textSecondary) }
            } header: {
                Text("Gemini API 키")
            } footer: {
                Text("키는 이 Mac의 로그인 Keychain(항목 이름 “Maru – Gemini API 키”)에만 저장되며 화면·로그에 다시 표시하지 않습니다. Gemini Live와 Gemini 교정에만 쓰이고, 완전 로컬은 키 없이 동작합니다.")
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        do {
            try model.saveKey(draft)
            draft = ""
            message = "저장했습니다."
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - 이름 사전

private struct DictionarySettings: View {
    @Environment(AppModel.self) private var model
    @ViewState private var selection: DictionaryEntry.ID?
    @ViewState private var probe = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("짧은 이름·용어를 표준형과 자주 틀리는 변형으로 등록합니다. Gemini 교정이 켜져 있으면, 최종 원문에 변형이 보일 때 그 후보만 Gemini에 물어 채택될 때만 해당 부분을 바꿉니다.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Table(of: Binding<DictionaryEntry>.self, selection: $selection) {
                TableColumn("표준형") { $entry in
                    TextField("예: Kubernetes", text: $entry.canonical)
                }
                .width(min: 120, ideal: 160)
                TableColumn("변형 (쉼표로 구분)") { $entry in
                    TextField("예: 쿠버네티스, 큐버네티스", text: Binding(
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
                } label: { Label("추가", systemImage: "plus") }
                Button(role: .destructive) {
                    model.dictionary.removeAll { $0.id == selection }
                    selection = nil
                } label: { Label("삭제", systemImage: "minus") }
                .disabled(selection == nil)
                Spacer()
                Text("\(model.dictionary.filter(\.isUsable).count)개 사용 중")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Divider()
            Text("일치 미리보기 (이 Mac에서만 계산, 전송 없음)").font(.caption.weight(.medium))
            TextField("문장을 입력해 어떤 부분이 교정 후보가 되는지 확인", text: $probe)
            let groups = DictionaryMatcher.groups(in: probe, entries: model.dictionary)
            if !probe.isEmpty {
                if groups.isEmpty {
                    Text("후보 없음 — Gemini로 아무것도 보내지 않습니다.").font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                        Text("“\(g.original)” \(g.ranges.count)곳 → 후보: \(g.candidates.joined(separator: ", "))")
                            .font(.caption)
                    }
                    Text("전송될 문맥 예: \(DictionaryMatcher.boundedContext(source: probe, focus: groups[0].ranges.first))")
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

    var body: some View {
        Form {
            Section {
                ForEach(NetworkScope.allCases) { s in
                    ScopeRow(scope: s, current: model.scope, showsSent: true)
                        .padding(.vertical, 2)
                }
            } header: {
                Text("네트워크 범위")
            } footer: {
                Text("체크 표시가 현재 범위입니다. 일반 탭의 처리 엔진과 Gemini 교정으로 바꿉니다.")
                    .foregroundStyle(Theme.textSecondary)
            }
            Section("저장하지 않는 것") {
                Label("대화 기록(원문·번역)은 메모리에만 있고 파일로 저장하지 않습니다", systemImage: "doc.badge.ellipsis")
                Label("오디오 파일을 만들지 않습니다", systemImage: "waveform.slash")
                Label("인식·번역 내용을 로그로 남기지 않습니다", systemImage: "text.page.slash")
                Label("화자 구분이나 음성 출력(스피커 재생)을 하지 않습니다", systemImage: "speaker.slash")
            }
            Section("저장하는 것") {
                Label("설정(처리 엔진, 방향, 마이크, 모델 선택, 자막 글자 크기)과 이름 사전 — 사용자 기본값", systemImage: "gearshape")
                Label("Gemini API 키 — 로그인 Keychain", systemImage: "key")
                Label("Whisper 모델 파일 — ~/Library/Application Support/Maru/Models", systemImage: "cpu")
            }
        }
        .formStyle(.grouped)
    }
}
