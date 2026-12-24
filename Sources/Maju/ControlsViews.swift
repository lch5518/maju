import LocalKit
import MajuCapture
import MajuCore
import MajuEngines
import SwiftUI

// 모든 창(메인 창 툴바, 메뉴 막대 창, 자막 창, 설정)이 같이 쓰는 컨트롤.
// 같은 선택에는 어디서나 같은 이름과 같은 종류의 컨트롤을 씁니다.
//   방향 → 세그먼트 · 처리 엔진 → 팝업 메뉴 · Gemini 교정 → 스위치 · 마이크 → 팝업 메뉴 · 시작/정지 → 강조 버튼

// MARK: - 시작/정지

/// 컨트롤이 놓이는 곳. 크기만 달라지고 이름·기호·색은 같습니다.
/// - toolbar / panel: 시스템 유리 강조 버튼(`.glassProminent`).
/// - floating: 늘 떠 있는 자막 창. 이 창은 보통 활성 창이 아니어서(다른 앱을 쓰는 중) 시스템 강조 버튼은 색이 빠집니다.
///   상태 색(강조색/빨강)이 늘 보이도록 같은 모양의 채운 알약을 씁니다. 투명도 줄이기에서도 그대로 불투명합니다.
enum ControlPlacement { case toolbar, panel, floating }

/// 연속 통역 시작/정지. 대기 중에는 시스템 강조색, 통역 중에는 시스템 빨강(녹음 중과 같은 의미)입니다.
struct StartStopButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    var placement: ControlPlacement = .toolbar

    var body: some View {
        let phase = model.session.phase
        let running = model.isRunning
        let tint = running ? Theme.live : Theme.accent
        Group {
            if placement == .floating {
                Button { model.toggle() } label: {
                    label(phase: phase, running: running)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .contentShape(Capsule())
                }
                .buttonStyle(FloatingProminentStyle(fill: tint))
            } else {
                Button { model.toggle() } label: {
                    label(phase: phase, running: running)
                        .frame(maxWidth: placement == .panel ? .infinity : nil)
                }
                .buttonStyle(.glassProminent)
                .tint(tint)
                .controlSize(placement == .panel ? .large : .regular)
            }
        }
        .disabled(phase == .stopping)
        .help(ShortcutText.help(model.shortcut.status, lang: lang))
        .accessibilityLabel(running
                            ? L("통역 정지", "Stop Interpreting", lang: lang)
                            : L("통역 시작", "Start Interpreting", lang: lang))
        .accessibilityHint(ShortcutText.accessibilityHint(model.shortcut.status, lang: lang))
    }

    private func label(phase: InterpreterSession.Phase, running: Bool) -> some View {
        Label {
            Text(Self.title(phase, lang: lang))
        } icon: {
            if phase == .starting || phase == .stopping {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: running ? "stop.fill" : "mic.fill")
            }
        }
        .labelStyle(.titleAndIcon)
    }

    static func title(_ phase: InterpreterSession.Phase) -> String { title(phase, lang: AppLanguage.active) }

    static func title(_ phase: InterpreterSession.Phase, lang: AppLanguage) -> String {
        switch phase {
        case .idle: lang.t("통역 시작", "Start")
        case .starting: lang.t("시작 중…", "Starting…")
        case .running: lang.t("통역 정지", "Stop")
        case .stopping: lang.t("정지 중…", "Stopping…")
        }
    }
}

/// 자막 창의 시작/정지: 시스템 색으로 채운 알약. 눌림은 농도로만 보여 배치가 흔들리지 않습니다.
struct FloatingProminentStyle: ButtonStyle {
    let fill: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        // 흰 글자 대비를 위해 시스템 색을 18% 어둡게 (빨강 약 5:1, 기본 파랑 약 5.4:1).
        configuration.label
            .background(fill.mix(with: .black, by: configuration.isPressed ? 0.3 : 0.18), in: Capsule())
            .opacity(isEnabled ? 1 : 0.5)
    }
}

/// 세션 상태 이름: 대기 / 시작 중 / 통역 중 / 정지 중. 데모에서는 실행 중 상태에 "(데모)"를 붙입니다.
enum SessionStatus {
    static func title(_ phase: InterpreterSession.Phase, demo: Bool, lang: AppLanguage = AppLanguage.active) -> String {
        let base: String = switch phase {
        case .idle: lang.t("대기", "Ready")
        case .starting: lang.t("시작 중", "Starting")
        case .running: lang.t("통역 중", "Interpreting")
        case .stopping: lang.t("정지 중", "Stopping")
        }
        return demo && phase != .idle ? "\(base) \(lang.t("(데모)", "(Demo)"))" : base
    }

    /// 창 부제목: 상태와 (실행 중이면) 엔진 상태 문구.
    @MainActor
    static func subtitle(_ model: AppModel) -> String {
        let s = model.session
        let lang = model.language
        let title = Self.title(s.phase, demo: model.isDemo, lang: lang)
        if let status = s.status, s.phase != .idle {
            return "\(title) · \(localizedStatus(status, lang: lang))"
        }
        return title
    }

    /// 실행 중 표시 언어를 바꿨을 때 기존 엔진 상태 문구도 함께 전환합니다.
    static func localizedStatus(_ raw: String, lang: AppLanguage) -> String {
        let koLocal = "이 Mac 에서 인식 중 · "
        let enLocal = "Recognizing on this Mac · "
        if lang == .en, raw.hasPrefix(koLocal) {
            return enLocal + raw.dropFirst(koLocal.count)
        }
        if lang == .ko, raw.hasPrefix(enLocal) {
            return koLocal + raw.dropFirst(enLocal.count)
        }
        if lang == .en, raw == "데모 엔진 · 합성 대본 재생" {
            return "Demo engine · Playing synthetic script"
        }
        if lang == .ko, raw == "Demo engine · Playing synthetic script" {
            return "데모 엔진 · 합성 대본 재생"
        }
        return raw
    }
}

// MARK: - 방향

/// 방향 이름과 단축키.
enum DirectionChoice {
    static func title(_ d: Direction) -> String { title(d, lang: AppLanguage.active, pair: .defaultPair) }

    static func title(_ d: Direction, lang: AppLanguage, pair: LanguagePair = .defaultPair) -> String {
        d.label(in: lang, pair: pair)
    }

    /// 좁은 창에서 쓰는 이름 (접근성 이름은 전체 이름 그대로).
    static func shortTitle(_ d: Direction) -> String { shortTitle(d, lang: AppLanguage.active, pair: .defaultPair) }

    static func shortTitle(_ d: Direction, lang: AppLanguage, pair: LanguagePair = .defaultPair) -> String {
        if pair == .defaultPair, lang == .ko {
            switch d {
            case .auto: return "자동"
            case .enToKo: return "영 → 한"
            case .koToEn: return "한 → 영"
            }
        }
        return d.shortLabel(in: lang, pair: pair)
    }

    static func help(_ d: Direction) -> String { help(d, lang: AppLanguage.active, pair: .defaultPair) }

    static func help(_ d: Direction, lang: AppLanguage, pair: LanguagePair = .defaultPair) -> String {
        let a = Lang.displayName(pair.first, lang: lang)
        let b = Lang.displayName(pair.second, lang: lang)
        switch d {
        case .auto:
            return lang.t("말하는 언어(\(a)·\(b))를 감지해 상대 언어로 번역",
                          "Detect \(a) or \(b) and translate to the other")
        case .enToKo:
            return lang.t("\(a)만 듣고 \(b)로 번역", "Listen to \(a) and translate to \(b)")
        case .koToEn:
            return lang.t("\(b)만 듣고 \(a)로 번역", "Listen to \(b) and translate to \(a)")
        }
    }

    static func shortcut(_ d: Direction) -> String {
        switch d {
        case .auto: "⌘1"
        case .enToKo: "⌘2"
        case .koToEn: "⌘3"
        }
    }

    /// 드롭다운 표시용 언어 목록: 자주 쓰는 언어(상단)와 나머지 지원 언어(현재 표시 언어 기준 가나다/알파벳 순).
    static func groupedLanguages(_ supported: [String], lang: AppLanguage) -> (quick: [String], others: [String]) {
        let set = Set(supported)
        let quick = Lang.quickPick.filter { set.contains($0) }
        let quickSet = Set(quick)
        let others = supported.filter { !quickSet.contains($0) }.sorted {
            Lang.displayName($0, lang: lang).localizedStandardCompare(Lang.displayName($1, lang: lang)) == .orderedAscending
        }
        return (quick, others)
    }

    /// 드롭다운 항목 이름: 표시 이름 + 원어 이름 (서로 다를 때).
    static func menuItemLabel(_ code: String, lang: AppLanguage) -> String {
        let display = Lang.displayName(code, lang: lang)
        let native = Lang.nativeName(code)
        return display == native ? display : "\(display) (\(native))"
    }
}

/// 언어 하나를 고르는 드롭다운 메뉴 (현재 활성 모델/엔진이 지원하는 언어만 제공).
struct LanguageDropdown: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    let selected: String
    let roleLabel: String
    var short = false
    var stretch = false
    let onSelect: (String) -> Void

    var body: some View {
        let supported = model.supportedLanguages
        let grouped = DirectionChoice.groupedLanguages(supported, lang: lang)
        let title = short ? Lang.shortName(selected) : Lang.displayName(selected, lang: lang)
        Menu {
            ForEach(grouped.quick, id: \.self) { code in
                languageButton(code)
            }
            if !grouped.others.isEmpty {
                Divider()
                ForEach(grouped.others, id: \.self) { code in
                    languageButton(code)
                }
            }
            if model.session.mode == .local, model.localModel.family == .cohere {
                Divider()
                Text(L("Cohere 모델: \(supported.count)개 언어 지원 (Whisper·Gemini Live는 25개)",
                       "Cohere supports \(supported.count) languages (25 with Whisper or Gemini Live)",
                       lang: lang))
            }
        } label: {
            Text(title)
                .lineLimit(1)
        }
        .frame(maxWidth: stretch ? .infinity : nil)
        .accessibilityLabel("\(roleLabel), \(Lang.displayName(selected, lang: lang))")
    }

    private func languageButton(_ code: String) -> some View {
        Toggle(DirectionChoice.menuItemLabel(code, lang: lang),
               isOn: Binding(get: { selected == code }, set: { if $0 { onSelect(code) } }))
    }
}

/// 통역 언어 쌍 & 방향 드롭다운: [ 언어 A ▾ ]  [ ↔ / → / ← ▾ ]  [ 언어 B ▾ ].
/// ⌘1(양방향 자동), ⌘2(A → B), ⌘3(B → A) 단축키를 그대로 유지합니다.
struct DirectionPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    var short = false
    var stretch = false

    var body: some View {
        let pair = model.languagePair
        let dir = model.session.direction
        let firstName = Lang.displayName(pair.first, lang: lang)
        let secondName = Lang.displayName(pair.second, lang: lang)
        HStack(spacing: 4) {
            LanguageDropdown(selected: pair.first,
                             roleLabel: L("첫 번째 언어", "First language", lang: lang),
                             short: short, stretch: stretch) {
                model.setFirstLanguage($0)
            }
            Menu {
                Toggle(L("자동 감지 (\(firstName) ↔ \(secondName))",
                         "Auto-detect (\(firstName) ↔ \(secondName))", lang: lang),
                       isOn: Binding(get: { dir == .auto }, set: { if $0 { model.setDirection(.auto) } }))
                Toggle("\(firstName) → \(secondName)",
                       isOn: Binding(get: { dir == .enToKo }, set: { if $0 { model.setDirection(.enToKo) } }))
                Toggle("\(secondName) → \(firstName)",
                       isOn: Binding(get: { dir == .koToEn }, set: { if $0 { model.setDirection(.koToEn) } }))
                Divider()
                Button {
                    model.swapLanguages()
                } label: {
                    Label(L("언어 자리 바꾸기", "Swap Languages", lang: lang), systemImage: "arrow.left.arrow.right")
                }
            } label: {
                directionBadge(dir)
            }
            .fixedSize()
            .help(DirectionChoice.help(dir, lang: lang, pair: pair))
            .accessibilityLabel(L("통역 방향, \(DirectionChoice.title(dir, lang: lang, pair: pair))",
                                  "Interpretation direction, \(DirectionChoice.title(dir, lang: lang, pair: pair))",
                                  lang: lang))

            LanguageDropdown(selected: pair.second,
                             roleLabel: L("두 번째 언어", "Second language", lang: lang),
                             short: short, stretch: stretch) {
                model.setSecondLanguage($0)
            }
        }
        .fixedSize(horizontal: !stretch, vertical: false)
        .help(L("통역 언어·방향 · 자동 ⌘1 · \(firstName) → \(secondName) ⌘2 · \(secondName) → \(firstName) ⌘3",
                "Languages & direction · Auto ⌘1 · \(firstName) → \(secondName) ⌘2 · \(secondName) → \(firstName) ⌘3",
                lang: lang))
    }

    @ViewBuilder
    private func directionBadge(_ dir: Direction) -> some View {
        switch dir {
        case .auto:
            if short || stretch {
                Image(systemName: "arrow.left.arrow.right")
            } else {
                Label(L("자동", "Auto", lang: lang), systemImage: "arrow.left.arrow.right")
                    .labelStyle(.titleAndIcon)
            }
        case .enToKo:
            Image(systemName: "arrow.right")
        case .koToEn:
            Image(systemName: "arrow.left")
        }
    }
}

// MARK: - 처리 엔진 · 교정 · 마이크 (네 선택은 서로 독립)

enum EngineChoice {
    static func title(_ m: ProcessingMode) -> String { title(m, lang: AppLanguage.active) }
    static func title(_ m: ProcessingMode, lang: AppLanguage) -> String { m.label(in: lang) }
    static var help: String { help(lang: AppLanguage.active) }
    static func help(lang: AppLanguage) -> String {
        lang.t("로컬: 음성을 이 Mac에서만 처리 (키 불필요) · Gemini Live: 음성을 Google로 전송",
               "Local: processes audio on this Mac only (no API key) · Gemini Live: streams audio to Google")
    }
}

/// 처리 엔진 팝업: 로컬 (이 Mac) / Gemini Live. 교정 스위치와 독립입니다.
struct EnginePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Picker(L("처리 엔진", "Engine", lang: lang),
               selection: Binding(get: { model.session.mode }, set: { model.setMode($0) })) {
            ForEach(ProcessingMode.allCases) { m in
                Text(EngineChoice.title(m, lang: lang)).tag(m)
            }
        }
        .pickerStyle(.menu)
        .help(EngineChoice.help(lang: lang))
    }
}

enum LocalModelChoice {
    static func menuLabel(_ m: LocalModel, installed: Bool, lang: AppLanguage = AppLanguage.active) -> String {
        let base = LocalModelInfo(m).shortTitle
        return installed ? base : "\(base) (\(lang.t("미설치", "Not installed")))"
    }

    static func help(lang: AppLanguage = AppLanguage.active) -> String {
        lang.t("이 Mac에서 실행할 로컬 음성 인식 모델. 통역 중 바꾸면 새 모델로 자동 전환됩니다.",
               "On-device speech recognition model. Switching while interpreting automatically reloads the new model.")
    }
}

/// 로컬 모델 팝업 (메뉴 막대 팝업·툴바 옵션 메뉴 공용).
struct LocalModelPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Picker(L("로컬 모델", "Local Model", lang: lang),
               selection: Binding(get: { model.localModel }, set: { model.localModel = $0 })) {
            ForEach(LocalModel.allCases, id: \.self) { m in
                Text(LocalModelChoice.menuLabel(m, installed: model.modelStates[m] == .installed, lang: lang))
                    .tag(m)
            }
        }
        .pickerStyle(.menu)
        .help(LocalModelChoice.help(lang: lang))
    }
}

/// Gemini 교정 스위치. 처리 엔진과 독립이고, 키가 저장되어 있어야 켤 수 있습니다.
struct CorrectionToggle: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Toggle(L("Gemini 교정", "Gemini Correction", lang: lang),
               isOn: Binding(get: { model.session.decisionEnabled }, set: { model.setDecision($0) }))
            .toggleStyle(.switch)
            .disabled(!model.hasKey)
            .help(Self.help(hasKey: model.hasKey, lang: lang))
    }

    static func help(hasKey: Bool, lang: AppLanguage = AppLanguage.active) -> String {
        hasKey
            ? lang.t("사전에 있는 이름 후보만 Gemini에 물어 교정합니다",
                     "Asks Gemini only about dictionary name candidates for correction")
            : lang.t("Gemini API 키를 저장하면 켤 수 있습니다 (설정 › Gemini)",
                     "Save a Gemini API key to enable (Settings › Gemini)")
    }
}

/// 마이크 팝업. 데모에서는 합성 입력 하나만 보이고 고를 수 없습니다(마이크를 열지 않음).
struct MicrophonePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Picker(L("마이크", "Microphone", lang: lang),
               selection: Binding(get: { model.selectedDeviceUID }, set: { model.selectDevice($0) })) {
            MicrophoneOptions()
        }
        .pickerStyle(.menu)
        .disabled(model.isDemo)
        .help(model.microphoneRoute.map { L("입력 경로: \($0)", "Input route: \($0)", lang: lang) }
              ?? L("마이크 선택", "Select Microphone", lang: lang))
    }
}

/// 마이크 선택지 (팝업과 툴바 메뉴가 같이 씀).
struct MicrophoneOptions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        if model.isDemo {
            Text(model.microphoneName).tag(model.selectedDeviceUID)
        } else {
            Text(L("시스템 기본값", "System Default", lang: lang) + (model.defaultDevice.map { " (\($0.name))" } ?? ""))
                .tag(String?.none)
            if !model.devices.isEmpty { Divider() }
            ForEach(model.devices) { d in
                Text(d.name).tag(Optional(d.id))
            }
            if let uid = model.selectedDeviceUID, !model.devices.contains(where: { $0.id == uid }) {
                Text(L("연결 안 됨 (저장된 장치)", "Disconnected (Saved Device)", lang: lang)).tag(Optional(uid))
            }
        }
    }
}

/// 메인 창 툴바의 "통역 옵션" 메뉴: 처리 엔진, Gemini 교정, 마이크, 설정.
/// 메뉴 막대의 "통역" 메뉴와 같은 이름을 씁니다.
struct InterpreterOptionsMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Menu {
            Picker(L("처리 엔진", "Engine", lang: lang),
                   selection: Binding(get: { model.session.mode }, set: { model.setMode($0) })) {
                ForEach(ProcessingMode.allCases) { m in
                    Text(EngineChoice.title(m, lang: lang)).tag(m)
                }
            }
            .pickerStyle(.inline)
            if model.session.mode == .local {
                Section {
                    Picker(L("로컬 모델", "Local Model", lang: lang),
                           selection: Binding(get: { model.localModel }, set: { model.localModel = $0 })) {
                        ForEach(LocalModel.allCases, id: \.self) { m in
                            Text(LocalModelChoice.menuLabel(m, installed: model.modelStates[m] == .installed, lang: lang))
                                .tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            Section {
                Toggle(L("Gemini 교정", "Gemini Correction", lang: lang),
                       isOn: Binding(get: { model.session.decisionEnabled }, set: { model.setDecision($0) }))
                    .disabled(!model.hasKey)
                if !model.hasKey {
                    Text(L("Gemini API 키가 있어야 켤 수 있습니다", "Requires a Gemini API key", lang: lang))
                }
            }
            Section {
                Picker(L("마이크", "Microphone", lang: lang),
                       selection: Binding(get: { model.selectedDeviceUID }, set: { model.selectDevice($0) })) {
                    MicrophoneOptions()
                }
                .pickerStyle(.menu)
                .disabled(model.isDemo)
            }
            Section {
                Button(L("설정…", "Settings…", lang: lang)) { SettingsWindow.show(using: openSettings) }
            }
        } label: {
            Label(L("통역 옵션", "Options", lang: lang), systemImage: "slider.horizontal.3")
        }
        .help(L("통역 옵션: 처리 엔진, Gemini 교정, 마이크", "Options: Engine, Gemini Correction, Microphone", lang: lang))
        .accessibilityLabel(L("통역 옵션", "Interpretation Options", lang: lang))
    }
}

// MARK: - 네트워크 범위

enum ScopeText {
    /// 화면과 VoiceOver 에 쓰는 한 문장. 범위 문구(`detail`)는 그대로 씁니다.
    static func line(_ scope: NetworkScope) -> String { line(scope, lang: AppLanguage.active) }

    static func line(_ scope: NetworkScope, lang: AppLanguage) -> String {
        "\(scope.title(in: lang)): \(scope.detail(in: lang))"
    }

    /// 범위마다 실제로 전송되는 것 (설정 › 개인정보).
    static func sent(_ s: NetworkScope) -> String { sent(s, lang: AppLanguage.active) }

    static func sent(_ s: NetworkScope, lang: AppLanguage) -> String {
        switch s {
        case .localOnly:
            lang.t("전송: 없음 · 키: 불필요", "Sent: Nothing · API key: Not required")
        case .localWithDecision:
            lang.t("전송: 사전 후보가 있는 최종 문장 일부(최대 \(DecisionLimits.maxContextCharacters)자)와 후보 표준형 · 오디오는 전송 안 함",
                   "Sent: Final sentence snippet (up to \(DecisionLimits.maxContextCharacters) chars) with dictionary candidates · No audio sent")
        case .live:
            lang.t("전송: 마이크 오디오(16 kHz 모노) · 교정 텍스트 없음",
                   "Sent: Microphone audio (16 kHz mono) · No correction text")
        case .liveWithDecision:
            lang.t("전송: 마이크 오디오, 교정용 문장 일부와 후보",
                   "Sent: Microphone audio, plus sentence snippets and candidates for correction")
        }
    }
}

/// 개인정보 한 문장: 범위 이름(굵게)과 정확한 범위 문구. 좁으면 줄바꿈하며 자르지 않습니다.
struct ScopeStatement: View {
    let scope: NetworkScope
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Label {
            Text("\(Text(scope.title(in: lang)).fontWeight(.semibold)): \(scope.detail(in: lang))")
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: Theme.scopeSymbol(scope))
                .foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(L("네트워크 범위, \(ScopeText.line(scope, lang: lang))",
                              "Network scope, \(ScopeText.line(scope, lang: lang))", lang: lang))
    }
}

/// 범위 한 줄 (비교 목록용). 현재 범위는 체크 표시로만 구분하고 흐리게 하지 않습니다.
struct ScopeRow: View {
    let scope: NetworkScope
    let current: NetworkScope
    var showsSent = false
    @Environment(\.appLanguage) private var lang

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: Theme.scopeSymbol(scope))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(scope.title(in: lang))
                    .foregroundStyle(Theme.text)
                Text(scope.detail(in: lang))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showsSent {
                    Text(ScopeText.sent(scope, lang: lang))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if scope == current {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(scope == current ? [.isSelected] : [])
    }
}

/// 네 범위 비교 (팝오버). 범위는 처리 엔진과 Gemini 교정의 조합으로 정해집니다.
struct ScopeComparison: View {
    let current: NetworkScope
    @Environment(\.appLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("네트워크 범위", "Network Scope", lang: lang))
                .font(.headline)
            Text(L("처리 엔진과 Gemini 교정의 조합으로 정해집니다. 툴바의 통역 옵션이나 설정에서 바꿉니다.",
                   "Determined by your Engine and Gemini Correction choices. Change them in toolbar Options or Settings.",
                   lang: lang))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(NetworkScope.allCases) { s in
                    ScopeRow(scope: s, current: current)
                        .padding(.vertical, 8)
                    if s != NetworkScope.allCases.last { Divider() }
                }
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}

// MARK: - 자막 창 열기/닫기

struct OverlayToggle: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let _ = model.captionsShortcut.layoutRevision
        let keySuffix = ShortcutText.captionsShortcutSymbol(model.captionsShortcut).map { " (\($0))" } ?? ""
        Toggle(isOn: Binding(get: { model.overlayOpen }, set: { on in
            if on { openWindow(id: WindowID.captions) } else { dismissWindow(id: WindowID.captions) }
        })) {
            Label(L("자막 창", "Captions", lang: lang), systemImage: "pip")
        }
        .toggleStyle(.button)
        .help(model.overlayOpen
              ? L("항상 위 자막 창 닫기\(keySuffix)", "Close always-on-top caption window\(keySuffix)", lang: lang)
              : L("항상 위 자막 창 열기\(keySuffix)", "Open always-on-top caption window\(keySuffix)", lang: lang))
        .accessibilityLabel(L("항상 위 자막 창", "Always-on-top caption window", lang: lang))
    }
}
