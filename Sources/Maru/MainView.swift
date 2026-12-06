import LocalKit
import MaruCore
import MaruEngines
import SwiftUI
import Translation

/// 메인 창: 위에 조작 두 줄(시작·방향 / 범위·처리·교정·마이크), 나머지는 모두 자막.
struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // 창 너비는 GeometryReader 로 잽니다. 내용 폭으로 재면 넘친 내용이 다시 넓은 배치를 고르는 고리가 생깁니다(실측).
        GeometryReader { geo in
            content(width: geo.size.width)
        }
        .background(Theme.chromeSurface)
        .task { await model.refreshPacks() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshModels()
            model.refreshDevices()
            Task { await model.refreshPacks() }
        }
    }

    private func content(width: CGFloat) -> some View {
        let layout = LayoutClass.forWidth(width)
        let gutter: CGFloat = layout == .compact ? 16 : 20
        return VStack(spacing: 0) {
            if model.isDemo || model.showsSampleNotice {
                SampleNotice()
            }
            ControlBar()
                .padding(.horizontal, gutter)
                .padding(.top, 12)
                .padding(.bottom, 10)
            DataPathBar(layout: layout)
                .padding(.horizontal, gutter)
                .padding(.bottom, 10)
            NoticeStack()
                .padding(.horizontal, gutter)
            Rectangle().fill(Theme.separator).frame(height: 1)
            CaptionList(width: width)
        }
        .frame(width: width)
    }
}

/// 첫 줄: 시작/정지와 상태, 방향, 자막 창·설정. 한 줄에 다 들어가지 않으면 방향을 다음 줄 전체 폭으로 내립니다.
private struct ControlBar: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                StartStopButton(size: .large)
                SessionStateView()
                Spacer(minLength: 8)
                DirectionChoice()
                Spacer(minLength: 8)
                OverlayToggle()
                SettingsButton()
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    StartStopButton(size: .large, showsShortcut: false)
                    SessionStateView()
                    Spacer(minLength: 0)
                    OverlayToggle(iconOnly: true)
                    SettingsButton(iconOnly: true)
                }
                DirectionChoice(stretch: true)
            }
        }
    }
}

struct SettingsButton: View {
    var iconOnly = false

    var body: some View {
        SettingsLink {
            if iconOnly {
                Image(systemName: "gearshape")
            } else {
                Label("설정", systemImage: "gearshape")
            }
        }
        .help("설정 (⌘,)")
        .accessibilityLabel("설정")
    }
}

/// 둘째 줄: 지금 무엇이 이 Mac 밖으로 나가는지(범위)와, 그것을 정하는 독립 선택들.
private struct DataPathBar: View {
    @Environment(AppModel.self) private var model
    let layout: LayoutClass

    var body: some View {
        let tint = Theme.scopeTint(model.scope)
        Group {
            if layout == .wide {
                HStack(alignment: .center, spacing: 16) {
                    ScopeSummary()
                    controls
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ScopeSummary()
                    controls
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.35)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("처리와 네트워크 범위")
    }

    private var controls: some View {
        FlowLayout(spacing: 16, lineSpacing: 8) {
            InlineLabeled(title: "처리") { ModePicker() }
            DecisionToggle()
            InlineLabeled(title: "마이크") { MicrophonePicker(maxWidth: layout == .compact ? 220 : 280) }
        }
        .fixedSize(horizontal: layout == .wide, vertical: true)
    }
}

/// 데모·표본 자막 표시. 실제 인식과 헷갈리지 않도록 자막이 남아 있는 동안 계속 보입니다.
/// 자세한 격리 범위는 도움말(마우스를 올리면)과 docs/UI-REVIEW.md 에 둡니다.
struct SampleNotice: View {
    @Environment(AppModel.self) private var model

    static let demoText = "화면 미리보기 · 합성 자막 · 마이크 꺼짐"
    static let demoHelp = "--ui-demo: 합성 대본과 합성 입력만 씁니다. 마이크, 음성 인식, 번역, 네트워크, Keychain 을 쓰지 않고 설정을 저장하지 않습니다."
    static let sampleText = "표본 자막 · 실제 인식 결과 아님"

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "theatermasks")
                .accessibilityHidden(true)
            Text(model.isDemo ? Self.demoText : Self.sampleText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if !model.isDemo {
                Button("표본 지우기") { model.clearSampleCaptions() }
                    .help("표본 자막만 지웁니다. 실제 통역 자막은 그대로 둡니다.")
                    .buttonStyle(.borderless)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Theme.demoText)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.demoSurface)
        .help(model.isDemo ? Self.demoHelp : "--demo-captions 로 넣은 표본입니다. 표본을 지우면 이 표시도 사라집니다.")
        .accessibilityElement(children: .combine)
    }
}

/// 준비 항목과 오류. 있을 때만 자리를 차지합니다.
private struct NoticeStack: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let blockers = model.blockers
        let error = model.errorMessage
        if !blockers.isEmpty || error != nil {
            VStack(spacing: 6) {
                if let error {
                    ErrorBanner(message: error) { model.dismissError() }
                }
                ForEach(blockers) { BlockerRow(blocker: $0) }
            }
            .padding(.bottom, 10)
        }
    }
}

struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.danger)
                .accessibilityLabel("오류")
            Text(message)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("닫기", action: dismiss)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.danger.opacity(0.4)))
    }
}

/// 시작 전에 필요한 준비 (모델·키·언어 팩·마이크 권한) — 실제 상태 기준.
struct BlockerRow: View {
    @Environment(AppModel.self) private var model
    let blocker: AppModel.Blocker

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(blocker == .microphone ? Theme.danger : Theme.warning)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(message)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.warning.opacity(0.35)))
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch blocker {
        case .model: "cpu"
        case .key: "key"
        case .packs: "character.bubble"
        case .microphone: "mic.slash"
        }
    }

    private var message: String {
        switch blocker {
        case .model(let m): "로컬 모델이 필요합니다: \(LocalModelInfo(m).title)"
        case .key: "이 범위는 Gemini API 키가 필요합니다. 완전 로컬(①)은 키 없이 동작합니다."
        case .packs: "Apple 번역 언어 팩(영어·한국어)을 내려받아야 이 Mac 에서 번역할 수 있습니다."
        case .microphone: "마이크 권한이 꺼져 있습니다."
        }
    }

    @ViewBuilder
    private var action: some View {
        switch blocker {
        case .model(let m): ModelInstallButton(model: m)
        case .key: SettingsLink { Text("키 입력…") }
        case .packs: PackDownloadButton()
        case .microphone: Button("시스템 설정 열기") { model.openMicrophoneSettings() }
        }
    }
}

/// 로컬 모델 설치 버튼 (실제 설치 상태 표시).
struct ModelInstallButton: View {
    @Environment(AppModel.self) private var model
    let model_: LocalModel

    init(model: LocalModel) { self.model_ = model }

    var body: some View {
        switch model.modelStates[model_] ?? .unknown {
        case .installed:
            Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.scopeTint(.localOnly))
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("내려받는 중…").foregroundStyle(Theme.textSecondary)
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Text("실패: \(message)").foregroundStyle(Theme.danger).lineLimit(1).help(message)
                Button("다시 시도") { model.install(model_) }
            }
        case .missing, .unknown:
            Button("내려받기") { model.install(model_) }
                .disabled(model.isDemo)
        }
    }
}

/// Apple 번역 언어 팩 내려받기 — translationTask + prepareTranslation() 로 시스템 다운로드 시트를 띄웁니다.
struct PackDownloadButton: View {
    @Environment(AppModel.self) private var model
    @ViewState private var configuration: TranslationSession.Configuration?
    @ViewState private var working = false
    @ViewState private var failure: String?

    var body: some View {
        HStack(spacing: 6) {
            if working {
                ProgressView().controlSize(.small)
                Text("언어 팩 준비 중…").foregroundStyle(Theme.textSecondary)
            } else if model.packsReady {
                Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.scopeTint(.localOnly))
            } else {
                if let failure { Text(failure).foregroundStyle(Theme.danger).lineLimit(1) }
                Button("언어 팩 내려받기") { begin() }
                    .disabled(model.isDemo || (model.packEnKo == .unsupported && model.packKoEn == .unsupported))
            }
        }
        .translationTask(configuration) { session in
            // 세션은 이 클로저 안에서만 쓰입니다 (시스템이 넘겨준 단일 소유 객체).
            nonisolated(unsafe) let session = session
            do {
                try await session.prepareTranslation()
                failure = nil
            } catch {
                failure = "취소되었거나 실패했습니다"
            }
            await model.refreshPacks()
            // 영→한 다음 한→영도 확인.
            if model.packKoEn == .downloadable, configuration?.source?.languageCode == .english {
                configuration = Self.config("ko", "en")
                return
            }
            working = false
        }
    }

    /// 고품질 팩을 명시해 내려받습니다 (MacTranslator 도 고품질 → 저지연 순으로 사용).
    /// 전략을 지정하지 않으면 실행 파일의 SDK 값에 따라 저지연 팩을 따로 내려받게 됩니다.
    static func config(_ from: String, _ to: String) -> TranslationSession.Configuration {
        let s = Locale.Language(identifier: from), t = Locale.Language(identifier: to)
        if #available(macOS 26.4, *) {
            return .init(source: s, target: t, preferredStrategy: .highFidelity)
        }
        return .init(source: s, target: t)
    }

    private func begin() {
        guard !model.isDemo else { return }
        working = true
        failure = nil
        let next = !model.packEnKo.isInstalled ? Self.config("en", "ko") : Self.config("ko", "en")
        if configuration?.source == next.source, configuration?.target == next.target {
            configuration?.invalidate() // 같은 쌍을 다시 요청
        } else {
            configuration = next
        }
    }
}
