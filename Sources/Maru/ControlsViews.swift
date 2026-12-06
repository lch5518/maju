import LocalKit
import MaruCapture
import MaruCore
import MaruEngines
import SwiftUI

// MARK: - 시작/정지

/// 채워진 버튼 모양. 눌림은 색 농도로만 보여 주어 배치가 흔들리지 않습니다.
struct FilledButtonStyle: ButtonStyle {
    var fill: Color
    var foreground: Color
    var radius: CGFloat = 10
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .background(fill.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
    }
}

/// 연속 통역 시작/정지. 대기 중에는 청록, 통역 중에는 빨강으로 상태와 동작을 함께 보여 줍니다.
struct StartStopButton: View {
    enum Size { case large, regular }
    @Environment(AppModel.self) private var model
    var size: Size = .large
    var showsShortcut = true
    var fullWidth = false

    var body: some View {
        let phase = model.session.phase
        let running = model.isRunning
        Button { model.toggle() } label: {
            HStack(spacing: 8) {
                ZStack {
                    if phase == .starting || phase == .stopping {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: running ? "stop.fill" : "mic.fill")
                    }
                }
                .frame(width: 18)
                Text(Self.title(phase))
                    .fontWeight(.semibold)
                if showsShortcut {
                    Text("⌘↩")
                        .font(.system(size: 12, weight: .medium))
                        .opacity(0.85)
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: size == .large ? 15 : 13))
            .padding(.horizontal, size == .large ? 16 : 12)
            .frame(minWidth: size == .large ? 150 : 96,
                   maxWidth: fullWidth ? .infinity : nil,
                   minHeight: size == .large ? 40 : 30)
        }
        .buttonStyle(FilledButtonStyle(fill: running ? Theme.live : Theme.accent,
                                       foreground: running ? Theme.onLive : Theme.onAccent))
        .disabled(phase == .stopping)
        .help("연속 통역 시작/정지 (⌘↩)")
        .accessibilityLabel(running ? "통역 정지" : "통역 시작")
        .accessibilityHint("단축키 Command-Return")
    }

    static func title(_ phase: InterpreterSession.Phase) -> String {
        switch phase {
        case .idle: "통역 시작"
        case .starting: "시작 중…"
        case .running: "정지"
        case .stopping: "정지 중…"
        }
    }
}

/// 시작 버튼 옆 상태: 대기 / 통역 중 + 엔진 상태 문구 + 입력 레벨.
struct SessionStateView: View {
    @Environment(AppModel.self) private var model
    var showsLevel = true

    var body: some View {
        let s = model.session
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(s.phase == .running ? Theme.live : Theme.textSecondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(Self.title(s.phase, demo: model.isDemo))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            if let status = s.status, s.phase != .idle {
                Text(status)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(status)
            }
            if showsLevel, s.phase == .running {
                LevelMeter(level: s.inputLevel, active: true)
                    .frame(width: 96)
            }
        }
        .frame(minWidth: 96, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    static func title(_ phase: InterpreterSession.Phase, demo: Bool) -> String {
        let base: String = switch phase {
        case .idle: "대기"
        case .starting: "시작 중"
        case .running: "통역 중"
        case .stopping: "정지 중"
        }
        return demo && phase != .idle ? "\(base) (데모)" : base
    }
}

// MARK: - 방향

/// 통역 방향: 자동 감지 / 영어 → 한국어 / 한국어 → 영어.
/// 선택한 칸은 글자색과 바탕을 뒤집어(검정 바탕 흰 글자, 어두운 모양에서는 반대) 멀리서도 보이게 합니다.
struct DirectionChoice: View {
    @Environment(AppModel.self) private var model
    var stretch = false
    var height: CGFloat = 34

    var body: some View {
        let current = model.session.direction
        HStack(spacing: 3) {
            ForEach(Direction.allCases) { d in
                let selected = current == d
                Button { model.setDirection(d) } label: {
                    Text(Self.title(d))
                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(maxWidth: stretch ? .infinity : nil, minHeight: height)
                        .foregroundStyle(selected ? Theme.readingSurface : Theme.text)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.text)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(Self.help(d)) (\(Self.shortcut(d)))")
                .accessibilityLabel(d.label)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityHint(Self.help(d))
            }
        }
        .padding(3)
        .background(Theme.track, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("통역 방향")
    }

    static func title(_ d: Direction) -> String {
        switch d {
        case .auto: "자동 감지"
        case .enToKo: "영어 → 한국어"
        case .koToEn: "한국어 → 영어"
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

// MARK: - 처리 엔진 · 교정 · 마이크 (네 선택은 서로 독립)

/// 처리 엔진(로컬/Gemini Live) 선택 — 교정 토글과 독립.
struct ModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("처리", selection: Binding(get: { model.session.mode }, set: { model.setMode($0) })) {
            Text("로컬 (이 Mac)").tag(ProcessingMode.local)
            Text("Gemini Live").tag(ProcessingMode.live)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("로컬: 음성을 이 Mac에서만 처리 (키 불필요) · Gemini Live: 음성을 Google로 전송")
        .accessibilityLabel("처리 엔진")
    }
}

/// Gemini 교정(Decision) 토글 — 처리 엔진과 독립.
struct DecisionToggle: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Toggle(isOn: Binding(get: { model.session.decisionEnabled }, set: { model.setDecision($0) })) {
            Text("Gemini 교정")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .fixedSize()
        .disabled(!model.hasKey)
        .help(model.hasKey
              ? "사전에 있는 이름 후보만 Gemini 에 물어 교정합니다"
              : "Gemini API 키를 저장하면 켤 수 있습니다 (설정 › Gemini)")
    }
}

/// 마이크 선택 (실제 경로는 도움말에). 데모에서는 합성 입력임을 그대로 표시합니다.
struct MicrophonePicker: View {
    @Environment(AppModel.self) private var model
    var maxWidth: CGFloat = 230

    var body: some View {
        if model.isDemo {
            Label(model.microphoneName, systemImage: model.microphoneSymbol)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .help(model.microphoneRoute ?? "")
        } else {
            Picker(selection: Binding(get: { model.selectedDeviceUID }, set: { model.selectDevice($0) })) {
                Text("시스템 기본값" + (model.defaultDevice.map { " (\($0.name))" } ?? ""))
                    .tag(String?.none)
                if !model.devices.isEmpty { Divider() }
                ForEach(model.devices) { d in
                    Text(d.name).tag(Optional(d.id))
                }
                if let uid = model.selectedDeviceUID, !model.devices.contains(where: { $0.id == uid }) {
                    Text("연결 안 됨 (저장된 장치)").tag(Optional(uid))
                }
            } label: {
                Label("마이크", systemImage: model.microphoneSymbol)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: maxWidth)
            .help(model.microphoneRoute.map { "입력 경로: \($0)" } ?? "마이크 선택")
            .accessibilityLabel("마이크")
        }
    }
}

/// 짧은 이름표 + 컨트롤.
struct InlineLabeled<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            content
        }
    }
}

// MARK: - 네트워크 범위

enum ScopeText {
    /// 화면과 VoiceOver 에 쓰는 한 줄. 범위 문구(`detail`)는 그대로 씁니다.
    static func line(_ scope: NetworkScope) -> String {
        "\(scope.badge) \(scope.title) · \(scope.detail)"
    }
}

/// 현재 범위 한 줄: 번호·이름(굵게) + 정확한 범위 문구. 좁으면 문구가 다음 줄로 넘어가며 잘리지 않습니다.
struct ScopeSummary: View {
    @Environment(AppModel.self) private var model
    var showsLegendButton = true
    @ViewState private var showingLegend = false

    var body: some View {
        let s = model.scope
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: Theme.scopeSymbol(s))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.scopeTint(s))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text("\(Text("\(s.badge) \(s.title)").fontWeight(.semibold).foregroundStyle(Theme.text))   \(Text(s.detail).foregroundStyle(Theme.textSecondary))")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("네트워크 범위 \(ScopeText.line(s))")
            if showsLegendButton {
                Button {
                    showingLegend.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 14))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("네 가지 네트워크 범위 비교")
                .accessibilityLabel("네 가지 네트워크 범위 비교")
                .popover(isPresented: $showingLegend, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("네트워크 범위").font(.headline)
                        Text("처리 엔진(로컬/Gemini Live)과 Gemini 교정 스위치의 조합으로 정해집니다.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                        ScopeLegend(current: s)
                    }
                    .padding(16)
                    .frame(width: 540)
                }
            }
        }
    }
}

/// 네 범위 비교. 현재 범위는 테두리와 체크 표시로 구분합니다 (흐리게 처리하지 않음).
struct ScopeLegend: View {
    let current: NetworkScope

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                cell(.localOnly)
                cell(.localWithDecision)
            }
            GridRow {
                cell(.live)
                cell(.liveWithDecision)
            }
        }
    }

    private func cell(_ s: NetworkScope) -> some View {
        let isCurrent = s == current
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: Theme.scopeSymbol(s))
                .foregroundStyle(Theme.scopeTint(s))
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text("\(s.badge) \(s.title)").fontWeight(.semibold)
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.scopeTint(s))
                            .accessibilityLabel("현재 범위")
                    }
                }
                .foregroundStyle(Theme.text)
                Text(s.detail)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isCurrent ? Theme.scopeTint(s).opacity(0.1) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(isCurrent ? Theme.scopeTint(s) : Theme.separator, lineWidth: isCurrent ? 1.5 : 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 자막 창 열기/닫기

struct OverlayToggle: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    var iconOnly = false

    var body: some View {
        Toggle(isOn: Binding(get: { model.overlayOpen }, set: { on in
            if on { openWindow(id: WindowID.captions) } else { dismissWindow(id: WindowID.captions) }
        })) {
            if iconOnly {
                Image(systemName: "pip")
            } else {
                Label("자막 창", systemImage: "pip")
            }
        }
        .toggleStyle(.button)
        .help(model.overlayOpen ? "항상 위 자막 창 닫기 (⇧⌘K)" : "항상 위 자막 창 열기 (⇧⌘K)")
        .accessibilityLabel("항상 위 자막 창")
    }
}
