import LocalKit
import MaruCore
import MaruEngines
import SwiftUI
import Translation

/// 메인 창.
/// - 창 툴바(시스템 Liquid Glass): 통역 시작/정지 · 방향 세그먼트 · 자막 창 · 통역 옵션(처리 엔진, Gemini 교정, 마이크).
///   제목 옆 부제목에 상태(대기 / 통역 중 · 엔진 상태)를 보입니다.
/// - 내용: 번역을 읽는 면 하나. 준비·오류 안내는 있을 때만 위에 뜹니다.
/// - 아래 막대: 지금 무엇이 이 Mac 밖으로 나가는지 한 문장과 입력 장치.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var width: CGFloat = LaunchOptions.current.demo?.mainSize?.width ?? 980

    var body: some View {
        let layout = LayoutClass.forWidth(width)
        CaptionList(width: width)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .safeAreaBar(edge: .top) { NoticeStack(width: width) }
            .safeAreaBar(edge: .bottom) { PrivacyBar(layout: layout) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .navigationTitle("마루 통역")
            .navigationSubtitle(SessionStatus.subtitle(model))
            .toolbar { MainToolbar(layout: layout) }
            .toolbar(removing: layout == .compact ? .title : nil)
            .task { await model.refreshPacks() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refreshModels()
                model.refreshDevices()
                Task { await model.refreshPacks() }
            }
    }
}

/// 창 툴바. 항목은 시스템이 유리 묶음으로 그립니다.
/// 좁은 창(최소 520pt)에서도 시작/정지와 세 방향이 툴바에 그대로 남도록 방향 이름을 줄이고 창 제목을 숨깁니다.
struct MainToolbar: ToolbarContent {
    let layout: LayoutClass

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            StartStopButton(placement: .toolbar)
        }
        // 강조 버튼은 자체가 유리라서 공용 유리 바탕 위에 겹치지 않게 따로 둡니다.
        .sharedBackgroundVisibility(.hidden)

        ToolbarItem(placement: .principal) {
            DirectionPicker(short: layout == .compact)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            OverlayToggle()
            InterpreterOptionsMenu()
        }
    }
}

/// 아래 막대: 개인정보 한 문장(범위 이름과 정확한 문구) + 네 범위 비교 버튼 + 입력 장치와 레벨.
struct PrivacyBar: View {
    @Environment(AppModel.self) private var model
    let layout: LayoutClass
    @ViewState private var showingScopes = false

    var body: some View {
        Group {
            if layout == .compact {
                VStack(alignment: .leading, spacing: 6) {
                    statement
                    InputIndicator()
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    statement
                    Spacer(minLength: 0)
                    InputIndicator()
                        .layoutPriority(-1)
                }
            }
        }
        // 자막과 같은 읽기 열에 맞춥니다 (아주 넓은 창에서도 왼쪽 끝이 자막과 같은 자리).
        .frame(maxWidth: CaptionMetrics.readingWidth, alignment: .leading)
        .padding(.horizontal, layout == .compact ? 20 : 32)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
    }

    private var statement: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ScopeStatement(scope: model.scope)
            Button {
                showingScopes.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .help("네 가지 네트워크 범위 비교")
            .accessibilityLabel("네 가지 네트워크 범위 비교")
            .popover(isPresented: $showingScopes, arrowEdge: .bottom) {
                ScopeComparison(current: model.scope)
            }
        }
    }
}

/// 지금(또는 시작하면) 듣는 입력 장치. 통역 중에는 입력 레벨이 함께 보입니다. 바꾸는 곳은 통역 옵션과 설정입니다.
struct InputIndicator: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: model.microphoneSymbol)
                .accessibilityHidden(true)
            Text(model.microphoneName)
                .lineLimit(1)
                .truncationMode(.middle)
            if model.isRunning {
                LevelMeter(level: model.session.inputLevel, active: true)
                    .frame(width: 56)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
        }
        .foregroundStyle(Theme.textSecondary)
        .help(model.microphoneRoute.map { "입력 경로: \($0)" } ?? "마이크")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("마이크, \(model.microphoneName)")
        .accessibilityValue(model.isRunning ? "입력 레벨 \(Int(LevelMeter.fraction(model.session.inputLevel) * 100))%" : "")
    }
}

/// 데모·표본 자막 표시 문구. 실제 인식과 헷갈리지 않도록 자막이 남아 있는 동안 계속 보입니다.
/// 자세한 격리 범위는 도움말(마우스를 올리면)과 docs/UI-REVIEW.md 에 둡니다.
enum SampleNotice {
    static let demoText = "화면 미리보기 · 합성 자막 · 마이크 꺼짐"
    static let demoHelp = "--ui-demo: 합성 대본과 합성 입력만 씁니다. 마이크, 음성 인식, 번역, 네트워크, Keychain을 쓰지 않고 설정을 저장하지 않습니다."
    static let sampleText = "표본 자막 · 실제 인식 결과 아님"
    static let sampleHelp = "--demo-captions 로 넣은 표본입니다. 표본을 지우면 이 표시도 사라집니다."
}

/// 위쪽 안내: 오류, 시작 전 준비 항목, 데모·표본 표시. 있을 때만 자리를 차지하고 자막 위에 유리로 뜹니다.
private struct NoticeStack: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat

    var body: some View {
        let blockers = model.blockers
        let error = model.errorMessage
        let sample = model.isDemo || model.showsSampleNotice
        if !blockers.isEmpty || error != nil || sample {
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 6) {
                    if let error {
                        NoticeRow(symbol: "exclamationmark.triangle.fill", tint: Theme.danger, text: error,
                                  accessibilityPrefix: "오류") {
                            Button("닫기") { model.dismissError() }
                        }
                    }
                    ForEach(blockers) { BlockerRow(blocker: $0) }
                    if sample {
                        NoticeRow(symbol: "theatermasks", tint: Theme.textSecondary,
                                  text: model.isDemo ? SampleNotice.demoText : SampleNotice.sampleText,
                                  compact: true) {
                            if !model.isDemo {
                                Button("표본 지우기") { model.clearSampleCaptions() }
                                    .help("표본 자막만 지웁니다. 실제 통역 자막은 그대로 둡니다.")
                            }
                        }
                        .help(model.isDemo ? SampleNotice.demoHelp : SampleNotice.sampleHelp)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: CaptionMetrics.readingWidth)
            .padding(.horizontal, LayoutClass.forWidth(width) == .compact ? 12 : 24)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
        }
    }
}

/// 안내 한 줄: 의미 색 기호 + 문장 + 동작 버튼. 유리 면(투명도 줄이기에서는 불투명 면).
struct NoticeRow<Action: View>: View {
    let symbol: String
    let tint: Color
    let text: String
    var accessibilityPrefix: String?
    /// 내용 폭만 차지하는 작은 알약 모양 (데모·표본 표시).
    var compact = false
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: compact ? 8 : 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: compact ? nil : 18)
                .accessibilityLabel(accessibilityPrefix ?? "")
                .accessibilityHidden(accessibilityPrefix == nil)
            Text(text)
                .foregroundStyle(compact ? Theme.textSecondary : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: compact ? nil : .infinity, alignment: .leading)
            action
        }
        .font(compact ? .callout : .body)
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 6 : 9)
        .glassSurface(in: RoundedRectangle(cornerRadius: compact ? 16 : 14, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// 시작 전에 필요한 준비 (모델·키·언어 팩·마이크 권한) — 실제 상태 기준.
struct BlockerRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let blocker: AppModel.Blocker

    var body: some View {
        NoticeRow(symbol: symbol, tint: blocker == .microphone ? Theme.danger : Theme.warning, text: message) {
            action
        }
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
        case .model(let m): "로컬 음성 인식 모델이 필요합니다: \(LocalModelInfo(m).title) (내려받기 \(LocalModelInfo(m).downloadSize), 한 번만)"
        case .key: "이 범위는 Gemini API 키가 필요합니다. 완전 로컬은 키 없이 동작합니다."
        case .packs: "Apple 번역 언어 팩(영어·한국어)을 내려받아야 이 Mac에서 번역할 수 있습니다."
        case .microphone: "마이크 권한이 꺼져 있습니다."
        }
    }

    @ViewBuilder
    private var action: some View {
        switch blocker {
        case .model(let m):
            HStack(spacing: 6) {
                ModelInstallButton(model: m)
                Button("다른 모델…") {
                    model.settingsTab = .models
                    SettingsWindow.show(using: openSettings)
                }
                .help("설정 › 로컬 모델에서 Whisper·Cohere 모델을 비교해 고릅니다")
            }
        case .key:
            Button("키 입력…") {
                model.settingsTab = .gemini
                SettingsWindow.show(using: openSettings)
            }
        case .packs: PackDownloadButton()
        case .microphone: Button("시스템 설정 열기") { model.openMicrophoneSettings() }
        }
    }
}

/// 로컬 모델 설치 버튼 (실제 설치 상태 표시): 내려받기·진행률·취소·이어받기·다시 시도.
struct ModelInstallButton: View {
    @Environment(AppModel.self) private var model
    let model_: LocalModel

    init(model: LocalModel) { self.model_ = model }

    var body: some View {
        let info = LocalModelInfo(model_)
        switch model.modelStates[model_] ?? .unknown {
        case .installed:
            Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                .help("이 Mac에 있어 인터넷 없이 인식합니다")
                .accessibilityLabel("\(info.title) 설치됨, 인터넷 없이 사용 가능")
        case .installing(let p):
            HStack(spacing: 6) {
                if let p, p.totalBytes > 0 {
                    ProgressView(value: p.fraction)
                        .frame(width: 110)
                        .accessibilityLabel("\(info.title) 내려받는 중")
                        .accessibilityValue("\(Int(p.fraction * 100))퍼센트")
                    Text(p.phase == .finishing ? "마무리 중…" : p.phase == .checking ? "받은 부분 확인 중…"
                         : "\(LocalModelInfo.size(p.completedBytes)) / \(LocalModelInfo.size(p.totalBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView().controlSize(.small)
                    Text("내려받기 준비 중…").foregroundStyle(Theme.textSecondary)
                }
                Button("취소") { model.cancelInstall(model_) }
                    .help("받은 부분은 남겨 두고 다음에 이어서 받습니다")
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Text("실패: \(message)").foregroundStyle(Theme.danger).lineLimit(1).help(message)
                Button(resumeTitle) { model.install(model_) }
            }
        case .missing, .unknown:
            Button(resumeTitle) { model.install(model_) }
                .disabled(model.isDemo)
                .help("\(info.title): 고정된 파일을 Hugging Face에서 받아 SHA-256을 확인합니다. 설치 뒤에는 인터넷 없이 동작합니다.")
        }
    }

    private var resumeTitle: String {
        let done = model.resumableBytes[model_] ?? 0
        if done > 0 { return "이어서 받기 (\(LocalModelInfo.size(done)) 받음)" }
        return "내려받기 (\(LocalModelInfo(model_).downloadSize))"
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
                Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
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
