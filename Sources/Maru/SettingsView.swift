import LocalKit
import MaruCapture
import MaruCore
import MaruEngines
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("일반", systemImage: "slider.horizontal.3") { GeneralSettings() }
            Tab("로컬 모델", systemImage: "cpu") { ModelSettings() }
            Tab("언어 팩", systemImage: "character.bubble") { PackSettings() }
            Tab("Gemini", systemImage: "key") { KeySettings() }
            Tab("이름 사전", systemImage: "character.book.closed") { DictionarySettings() }
            Tab("개인정보", systemImage: "lock.shield") { PrivacySettings() }
        }
        .frame(width: 680, height: 600)
    }
}

// MARK: - 일반

/// 데모에서는 설정 화면의 설치·키 상태가 합성 값임을 밝힙니다.
private struct DemoSettingsNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isDemo {
            Label("데모 모드: 아래 설치·키 상태는 합성 값이며, 바꾼 설정은 메모리에만 남습니다.", systemImage: "theatermasks")
                .font(.callout)
                .foregroundStyle(Theme.demoText)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.demoSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            DemoSettingsNote()
            Section {
                LabeledContent("방향") {
                    Picker("방향", selection: Binding(get: { model.session.direction }, set: { model.setDirection($0) })) {
                        ForEach(Direction.allCases) { d in Text(DirectionChoice.title(d)).tag(d) }
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                }
                LabeledContent("처리 엔진") { ModePicker() }
                LabeledContent("Gemini 교정") { DecisionToggle().labelsHidden() }
                ScopeLegend(current: model.scope)
                    .padding(.vertical, 4)
            } header: {
                Text("통역과 네트워크 범위")
            } footer: {
                Text("방향, 처리 엔진, Gemini 교정, 마이크는 서로 독립된 선택입니다. 범위는 처리 엔진과 교정의 조합으로 정해집니다.")
            }
            Section("마이크") {
                LabeledContent("입력 장치") { MicrophonePicker(maxWidth: 300) }
                if let route = model.microphoneRoute {
                    LabeledContent("입력 경로", value: route)
                }
                Text("선택한 장치 하나의 스트림을 16 kHz 모노 Float32 로 변환해 현재 엔진에 순서대로 보냅니다. 장치가 분리되면 기본 마이크로 다시 연결합니다.")
                    .font(.caption)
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
                Text("자막 창은 항상 다른 창 위에 표시됩니다 (⇧⌘K). 메인 창 자막은 창 너비에 맞춰 커지고 여기서 정한 배율을 곱합니다.")
            }
        }
        .formStyle(.grouped)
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
                Text("모델 파일은 처음 한 번만 내려받으며, 이후 인식은 모두 이 Mac 에서 이뤄집니다. 성능 측정 결과는 docs/LOCAL.md 를 참고하세요.")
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
                Text("로컬 처리(①②)의 번역과, 교정 후 재번역(②④)은 이 Mac 의 Apple 번역으로 이뤄집니다. 내려받기는 macOS 시스템 창에서 진행되며, 상태는 실제 시스템 값을 그대로 보여 줍니다.")
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshPacks() }
    }

    private func packLabel(_ s: PackState) -> some View {
        Label(s.label, systemImage: s.isInstalled ? "checkmark.circle.fill" : (s == .checking ? "clock" : "arrow.down.circle"))
            .foregroundStyle(s.isInstalled ? Theme.scopeTint(.localOnly) : (s == .unsupported ? Theme.danger : Theme.warning))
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
                        Label(model.hasKey ? "Keychain 에 저장됨" : "저장된 키 없음",
                              systemImage: model.hasKey ? "checkmark.seal.fill" : "key.slash")
                            .foregroundStyle(model.hasKey ? Theme.scopeTint(.localOnly) : Theme.textSecondary)
                    }
                }
                // Return 으로는 저장하지 않습니다 (다른 곳에 치려던 글자가 실수로 키로 저장되지 않도록).
                SecureField("새 API 키", text: $draft)
                    .disabled(model.isDemo)
                HStack {
                    Button("Keychain 에 저장", action: save)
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
                Text("키는 이 Mac 의 로그인 Keychain(항목 이름 “Maru – Gemini API 키”)에만 저장되며 화면·로그에 다시 표시하지 않습니다. ③④ 범위와 교정(②④)에만 쓰이고, 로컬 전용(①)은 키 없이 동작합니다.")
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
            Text("짧은 이름·용어를 표준형과 자주 틀리는 변형으로 등록합니다. 최종 원문에 변형이 보이면 그 후보만 Gemini 에 물어(②④) 채택될 때만 해당 부분을 바꿉니다.")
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
            Text("일치 미리보기 (이 Mac 에서만 계산, 전송 없음)").font(.caption.weight(.medium))
            TextField("문장을 입력해 어떤 부분이 교정 후보가 되는지 확인", text: $probe)
            let groups = DictionaryMatcher.groups(in: probe, entries: model.dictionary)
            if !probe.isEmpty {
                if groups.isEmpty {
                    Text("후보 없음 — Gemini 로 아무것도 보내지 않습니다.").font(.caption).foregroundStyle(Theme.textSecondary)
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
    var body: some View {
        Form {
            Section("네 가지 네트워크 범위") {
                ForEach(NetworkScope.allCases) { s in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: Theme.scopeSymbol(s))
                            .foregroundStyle(Theme.scopeTint(s))
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(s.badge) \(s.title)").fontWeight(.medium)
                            Text(s.detail).font(.callout).foregroundStyle(Theme.textSecondary)
                            Text(sentDescription(s)).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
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

    private func sentDescription(_ s: NetworkScope) -> String {
        switch s {
        case .localOnly: "전송: 없음 · 키: 불필요"
        case .localWithDecision: "전송: 사전 후보가 있는 최종 문장 일부(최대 \(DecisionLimits.maxContextCharacters)자) + 후보 표준형 · 오디오는 전송 안 함"
        case .live: "전송: 마이크 오디오(16 kHz 모노) · 교정 텍스트 없음"
        case .liveWithDecision: "전송: 마이크 오디오 + 교정용 문장 일부와 후보"
        }
    }
}
