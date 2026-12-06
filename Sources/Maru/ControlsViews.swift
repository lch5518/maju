import LocalKit
import MaruCapture
import MaruCore
import MaruEngines
import SwiftUI

/// 시작/정지 큰 버튼.
struct StartStopButton: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let phase = model.session.phase
        Button {
            model.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: model.isRunning ? "stop.fill" : "mic.fill")
                Text(label(phase))
                    .fontWeight(.semibold)
            }
            .frame(minWidth: compact ? 0 : 120)
            .padding(.vertical, compact ? 2 : 6)
            .padding(.horizontal, compact ? 4 : 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(model.isRunning ? Theme.live : Theme.accent)
        .controlSize(compact ? .regular : .large)
        .disabled(phase == .stopping)
        .keyboardShortcut(compact ? nil : KeyboardShortcut(.return, modifiers: .command))
        .help("연속 통역 시작/정지 (⌘↩)")
    }

    private func label(_ phase: InterpreterSession.Phase) -> String {
        switch phase {
        case .idle: "통역 시작"
        case .starting: "시작 중…"
        case .running: "정지"
        case .stopping: "정지 중…"
        }
    }
}

/// 처리 엔진(로컬/Gemini Live) 선택 — 교정 토글과 독립.
struct ModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("처리", selection: Binding(get: { model.session.mode }, set: { model.setMode($0) })) {
            ForEach(ProcessingMode.allCases) { m in
                Label(m.shortLabel, systemImage: m == .local ? "laptopcomputer" : "waveform")
                    .tag(m)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("로컬: 음성을 이 Mac에서만 처리 (키 불필요) · Gemini Live: 음성을 Google로 전송")
    }
}

/// Gemini 교정(Decision) 토글 — 처리 엔진과 독립.
struct DecisionToggle: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Toggle(isOn: Binding(get: { model.session.decisionEnabled }, set: { model.setDecision($0) })) {
            Label("Gemini 교정", systemImage: "character.book.closed")
        }
        .toggleStyle(.switch)
        .disabled(!model.hasKey)
        .help(model.hasKey
              ? "사전에 있는 이름 후보만 Gemini 에 물어 교정합니다"
              : "Gemini API 키를 저장하면 켤 수 있습니다")
    }
}

/// 방향: 자동 / 영→한 / 한→영 버튼.
struct DirectionPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("방향", selection: Binding(get: { model.session.direction }, set: { model.setDirection($0) })) {
            ForEach(Direction.allCases) { d in
                Text(d.shortLabel).tag(d)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("자동: 말하는 언어를 감지 · 고정: 한쪽 방향으로만 통역")
    }
}

/// 현재 네트워크 범위. 메인 화면에서는 한 줄로 짧게, 네 범위 비교는 ⓘ 팝오버(또는 설정)에서 봅니다.
struct ScopeCard: View {
    @Environment(AppModel.self) private var model
    /// true 면 네 범위 비교를 카드 안에 펼쳐 보여 줍니다 (설정 화면용).
    var showsAll = false
    /// true 면 설명을 제목 아래 줄에 둡니다 (좁은 메뉴 막대 창). 범위 문구는 절대 잘리지 않게 합니다.
    var stacked = false
    @ViewState private var showingLegend = false

    var body: some View {
        let current = model.scope
        VStack(alignment: .leading, spacing: stacked ? 4 : 8) {
            HStack(spacing: 10) {
                Image(systemName: Theme.scopeSymbol(current))
                    .font(.title3)
                    .foregroundStyle(Theme.scopeTint(current))
                    .frame(width: 26)
                Text("\(current.badge) \(current.title)")
                    .font(.headline)
                    .fixedSize()
                if !stacked {
                    Text(current.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if !current.sendsAnything {
                    Pill(text: "키 불필요", symbol: "key.slash", tint: .green)
                }
                if !showsAll {
                    Button {
                        showingLegend.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("네 가지 네트워크 범위 비교")
                    .popover(isPresented: $showingLegend, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("네트워크 범위").font(.headline)
                            Text("처리 엔진(로컬/Gemini Live) × 교정 스위치로 정해집니다.")
                                .font(.caption).foregroundStyle(.secondary)
                            ScopeLegend(current: current)
                        }
                        .padding(14)
                        .frame(width: 520)
                    }
                }
            }
            if stacked {
                Text(current.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 36)
            }
            if showsAll {
                ScopeLegend(current: current)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, showsAll ? 12 : 8)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }
}

struct ScopeLegend: View {
    let current: NetworkScope

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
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
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(s.badge).fontWeight(.bold)
            VStack(alignment: .leading, spacing: 0) {
                Text(s.title).fontWeight(s == current ? .semibold : .regular)
                Text(s.detail).foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .opacity(s == current ? 1 : 0.55)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 마이크 선택 + 실제 경로 + 레벨.
struct MicrophoneRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: model.routeDevice?.transport.symbol ?? "mic.slash")
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Picker("마이크", selection: Binding(get: { model.selectedDeviceUID }, set: { model.selectDevice($0) })) {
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
            .labelsHidden()
            .frame(minWidth: 220, maxWidth: 300)
            if let route = model.routeDevice {
                Text("\(route.routeDescription) → 16 kHz 모노")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            LevelMeter(level: model.session.inputLevel, active: model.session.phase == .running)
                .frame(width: 110)
            Spacer(minLength: 0)
        }
    }
}
