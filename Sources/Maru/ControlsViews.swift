import LocalKit
import MaruCapture
import MaruCore
import MaruEngines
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
        .help(ShortcutText.help(model.shortcut.status))
        .accessibilityLabel(running ? "통역 정지" : "통역 시작")
        .accessibilityHint(ShortcutText.accessibilityHint(model.shortcut.status))
    }

    private func label(phase: InterpreterSession.Phase, running: Bool) -> some View {
        Label {
            Text(Self.title(phase))
        } icon: {
            if phase == .starting || phase == .stopping {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: running ? "stop.fill" : "mic.fill")
            }
        }
        .labelStyle(.titleAndIcon)
    }

    static func title(_ phase: InterpreterSession.Phase) -> String {
        switch phase {
        case .idle: "통역 시작"
        case .starting: "시작 중…"
        case .running: "통역 정지"
        case .stopping: "정지 중…"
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
    static func title(_ phase: InterpreterSession.Phase, demo: Bool) -> String {
        let base: String = switch phase {
        case .idle: "대기"
        case .starting: "시작 중"
        case .running: "통역 중"
        case .stopping: "정지 중"
        }
        return demo && phase != .idle ? "\(base) (데모)" : base
    }

    /// 창 부제목: 상태와 (실행 중이면) 엔진 상태 문구.
    @MainActor
    static func subtitle(_ model: AppModel) -> String {
        let s = model.session
        let title = Self.title(s.phase, demo: model.isDemo)
        if let status = s.status, s.phase != .idle { return "\(title) · \(status)" }
        return title
    }
}

// MARK: - 방향

/// 방향 이름과 단축키.
enum DirectionChoice {
    static func title(_ d: Direction) -> String {
        switch d {
        case .auto: "자동 감지"
        case .enToKo: "영어 → 한국어"
        case .koToEn: "한국어 → 영어"
        }
    }

    /// 좁은 창에서 쓰는 이름 (접근성 이름은 전체 이름 그대로).
    static func shortTitle(_ d: Direction) -> String {
        switch d {
        case .auto: "자동"
        case .enToKo: "영 → 한"
        case .koToEn: "한 → 영"
        }
    }

    static func help(_ d: Direction) -> String {
        switch d {
        case .auto: "말하는 언어(영어·한국어)를 감지해 상대 언어로 번역"
        case .enToKo: "영어만 듣고 한국어로 번역"
        case .koToEn: "한국어만 듣고 영어로 번역"
        }
    }

    static func shortcut(_ d: Direction) -> String {
        switch d {
        case .auto: "⌘1"
        case .enToKo: "⌘2"
        case .koToEn: "⌘3"
        }
    }
}

/// 통역 방향 세그먼트: 자동 감지 / 영어 → 한국어 / 한국어 → 영어 (⌘1/⌘2/⌘3).
struct DirectionPicker: View {
    @Environment(AppModel.self) private var model
    var short = false
    var stretch = false

    var body: some View {
        Picker("통역 방향", selection: Binding(get: { model.session.direction }, set: { model.setDirection($0) })) {
            ForEach(Direction.allCases) { d in
                Text(short ? DirectionChoice.shortTitle(d) : DirectionChoice.title(d))
                    .accessibilityLabel(d.label)
                    .tag(d)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize(horizontal: !stretch, vertical: false)
        .help("통역 방향 · 자동 감지 ⌘1 · 영어 → 한국어 ⌘2 · 한국어 → 영어 ⌘3")
    }
}

// MARK: - 처리 엔진 · 교정 · 마이크 (네 선택은 서로 독립)

enum EngineChoice {
    static func title(_ m: ProcessingMode) -> String { m.label }
    static let help = "로컬: 음성을 이 Mac에서만 처리 (키 불필요) · Gemini Live: 음성을 Google로 전송"
}

/// 처리 엔진 팝업: 로컬 (이 Mac) / Gemini Live. 교정 스위치와 독립입니다.
struct EnginePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("처리 엔진", selection: Binding(get: { model.session.mode }, set: { model.setMode($0) })) {
            ForEach(ProcessingMode.allCases) { m in
                Text(EngineChoice.title(m)).tag(m)
            }
        }
        .pickerStyle(.menu)
        .help(EngineChoice.help)
    }
}

/// Gemini 교정 스위치. 처리 엔진과 독립이고, 키가 저장되어 있어야 켤 수 있습니다.
struct CorrectionToggle: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Toggle("Gemini 교정", isOn: Binding(get: { model.session.decisionEnabled }, set: { model.setDecision($0) }))
            .toggleStyle(.switch)
            .disabled(!model.hasKey)
            .help(Self.help(hasKey: model.hasKey))
    }

    static func help(hasKey: Bool) -> String {
        hasKey ? "사전에 있는 이름 후보만 Gemini에 물어 교정합니다"
            : "Gemini API 키를 저장하면 켤 수 있습니다 (설정 › Gemini)"
    }
}

/// 마이크 팝업. 데모에서는 합성 입력 하나만 보이고 고를 수 없습니다(마이크를 열지 않음).
struct MicrophonePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("마이크", selection: Binding(get: { model.selectedDeviceUID }, set: { model.selectDevice($0) })) {
            MicrophoneOptions()
        }
        .pickerStyle(.menu)
        .disabled(model.isDemo)
        .help(model.microphoneRoute.map { "입력 경로: \($0)" } ?? "마이크 선택")
    }
}

/// 마이크 선택지 (팝업과 툴바 메뉴가 같이 씀).
struct MicrophoneOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isDemo {
            Text(model.microphoneName).tag(model.selectedDeviceUID)
        } else {
            Text("시스템 기본값" + (model.defaultDevice.map { " (\($0.name))" } ?? ""))
                .tag(String?.none)
            if !model.devices.isEmpty { Divider() }
            ForEach(model.devices) { d in
                Text(d.name).tag(Optional(d.id))
            }
            if let uid = model.selectedDeviceUID, !model.devices.contains(where: { $0.id == uid }) {
                Text("연결 안 됨 (저장된 장치)").tag(Optional(uid))
            }
        }
    }
}

/// 메인 창 툴바의 "통역 옵션" 메뉴: 처리 엔진, Gemini 교정, 마이크, 설정.
/// 메뉴 막대의 "통역" 메뉴와 같은 이름을 씁니다.
struct InterpreterOptionsMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Menu {
            Picker("처리 엔진", selection: Binding(get: { model.session.mode }, set: { model.setMode($0) })) {
                ForEach(ProcessingMode.allCases) { m in
                    Text(EngineChoice.title(m)).tag(m)
                }
            }
            .pickerStyle(.inline)
            Section {
                Toggle("Gemini 교정", isOn: Binding(get: { model.session.decisionEnabled }, set: { model.setDecision($0) }))
                    .disabled(!model.hasKey)
                if !model.hasKey {
                    Text("Gemini API 키가 있어야 켤 수 있습니다")
                }
            }
            Section {
                Picker("마이크", selection: Binding(get: { model.selectedDeviceUID }, set: { model.selectDevice($0) })) {
                    MicrophoneOptions()
                }
                .pickerStyle(.menu)
                .disabled(model.isDemo)
            }
            Section {
                Button("설정…") { SettingsWindow.show(using: openSettings) }
            }
        } label: {
            Label("통역 옵션", systemImage: "slider.horizontal.3")
        }
        .help("통역 옵션: 처리 엔진, Gemini 교정, 마이크")
        .accessibilityLabel("통역 옵션")
    }
}

// MARK: - 네트워크 범위

enum ScopeText {
    /// 화면과 VoiceOver 에 쓰는 한 문장. 범위 문구(`detail`)는 그대로 씁니다.
    static func line(_ scope: NetworkScope) -> String {
        "\(scope.title): \(scope.detail)"
    }

    /// 범위마다 실제로 전송되는 것 (설정 › 개인정보).
    static func sent(_ s: NetworkScope) -> String {
        switch s {
        case .localOnly: "전송: 없음 · 키: 불필요"
        case .localWithDecision: "전송: 사전 후보가 있는 최종 문장 일부(최대 \(DecisionLimits.maxContextCharacters)자)와 후보 표준형 · 오디오는 전송 안 함"
        case .live: "전송: 마이크 오디오(16 kHz 모노) · 교정 텍스트 없음"
        case .liveWithDecision: "전송: 마이크 오디오, 교정용 문장 일부와 후보"
        }
    }
}

/// 개인정보 한 문장: 범위 이름(굵게)과 정확한 범위 문구. 좁으면 줄바꿈하며 자르지 않습니다.
struct ScopeStatement: View {
    let scope: NetworkScope

    var body: some View {
        Label {
            Text("\(Text(scope.title).fontWeight(.semibold)): \(scope.detail)")
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: Theme.scopeSymbol(scope))
                .foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("네트워크 범위, \(ScopeText.line(scope))")
    }
}

/// 범위 한 줄 (비교 목록용). 현재 범위는 체크 표시로만 구분하고 흐리게 하지 않습니다.
struct ScopeRow: View {
    let scope: NetworkScope
    let current: NetworkScope
    var showsSent = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: Theme.scopeSymbol(scope))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(scope.title)
                    .foregroundStyle(Theme.text)
                Text(scope.detail)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showsSent {
                    Text(ScopeText.sent(scope))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("네트워크 범위")
                .font(.headline)
            Text("처리 엔진과 Gemini 교정의 조합으로 정해집니다. 툴바의 통역 옵션이나 설정에서 바꿉니다.")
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
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Toggle(isOn: Binding(get: { model.overlayOpen }, set: { on in
            if on { openWindow(id: WindowID.captions) } else { dismissWindow(id: WindowID.captions) }
        })) {
            Label("자막 창", systemImage: "pip")
        }
        .toggleStyle(.button)
        .help(model.overlayOpen ? "항상 위 자막 창 닫기 (⇧⌘K)" : "항상 위 자막 창 열기 (⇧⌘K)")
        .accessibilityLabel("항상 위 자막 창")
    }
}
