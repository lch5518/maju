import LocalKit
import MajuCore
import MajuEngines
import SwiftUI
import Translation

/// 메인 창.
/// - 창 툴바(시스템 Liquid Glass): 통역 시작/정지 · 방향 세그먼트 · 자막 창 · 통역 옵션(처리 엔진, Gemini 교정, 마이크).
///   제목 옆 부제목에 상태(대기 / 통역 중 · 엔진 상태)를 보입니다.
/// - 내용: 번역을 읽는 면 하나. 준비·오류 안내는 있을 때만 위에 뜹니다.
/// - 아래 막대: 지금 무엇이 이 Mac 밖으로 나가는지 한 문장과 입력 장치.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @ViewState private var width: CGFloat = LaunchOptions.current.demo?.mainSize?.width ?? 980

    var body: some View {
        let layout = LayoutClass.forWidth(width)
        CaptionList(width: width)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .safeAreaBar(edge: .top) { NoticeStack(width: width) }
            .safeAreaBar(edge: .bottom) { PrivacyBar(layout: layout) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .navigationTitle("Maju")
            .navigationSubtitle(SessionStatus.subtitle(model))
            .toolbar { MainToolbar(layout: layout) }
            .toolbar(removing: layout == .compact ? .title : nil)
            .task { await model.refreshPacks() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refreshLanguage()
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
    @Environment(\.appLanguage) private var lang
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
            .help(L("네 가지 네트워크 범위 비교", "Compare the four network scopes", lang: lang))
            .accessibilityLabel(L("네 가지 네트워크 범위 비교", "Compare the four network scopes", lang: lang))
            .popover(isPresented: $showingScopes, arrowEdge: .bottom) {
                ScopeComparison(current: model.scope)
            }
        }
    }
}

/// 지금(또는 시작하면) 듣는 입력 장치. 통역 중에는 입력 레벨이 함께 보입니다. 바꾸는 곳은 통역 옵션과 설정입니다.
struct InputIndicator: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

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
        .help(model.microphoneRoute.map { L("입력 경로: \($0)", "Input route: \($0)", lang: lang) }
              ?? L("마이크", "Microphone", lang: lang))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(L("마이크, \(model.microphoneName)", "Microphone, \(model.microphoneName)", lang: lang))
        .accessibilityValue(model.isRunning
                            ? L("입력 레벨 \(Int(LevelMeter.fraction(model.session.inputLevel) * 100))%",
                                "Input level \(Int(LevelMeter.fraction(model.session.inputLevel) * 100))%", lang: lang)
                            : "")
    }
}

/// 데모·표본 자막 표시 문구. 실제 인식과 헷갈리지 않도록 자막이 남아 있는 동안 계속 보입니다.
/// 자세한 격리 범위는 도움말(마우스를 올리면)과 docs/UI-REVIEW.md 에 둡니다.
enum SampleNotice {
    static var demoText: String { demoText(AppLanguage.active) }
    static var demoHelp: String { demoHelp(AppLanguage.active) }
    static var sampleText: String { sampleText(AppLanguage.active) }
    static var sampleHelp: String { sampleHelp(AppLanguage.active) }

    static func demoText(_ lang: AppLanguage) -> String {
        lang.t("화면 미리보기 · 합성 자막 · 마이크 꺼짐", "UI Preview · Synthetic Captions · Mic Off")
    }
    static func demoHelp(_ lang: AppLanguage) -> String {
        lang.t("--ui-demo: 합성 대본과 합성 입력만 씁니다. 마이크, 음성 인식, 번역, 네트워크, Keychain을 쓰지 않고 설정을 저장하지 않습니다.",
               "--ui-demo: Uses synthetic script and input only. No microphone, speech recognition, translation, network, Keychain, or saved settings.")
    }
    static func sampleText(_ lang: AppLanguage) -> String {
        lang.t("표본 자막 · 실제 인식 결과 아님", "Sample Captions · Not Live Recognition")
    }
    static func sampleHelp(_ lang: AppLanguage) -> String {
        lang.t("--demo-captions 로 넣은 표본입니다. 표본을 지우면 이 표시도 사라집니다.",
               "Loaded via --demo-captions. Clearing sample captions dismisses this notice.")
    }
}

/// 위쪽 안내: 오류, 시작 전 준비 항목, 데모·표본 표시. 있을 때만 자리를 차지하고 자막 위에 유리로 뜹니다.
private struct NoticeStack: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    let width: CGFloat

    var body: some View {
        let blockers = model.blockers
        let error = model.errorMessage
        let sample = model.isDemo || model.showsSampleNotice
        let update = model.updater.showsBanner
        if !blockers.isEmpty || error != nil || sample || update {
            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 6) {
                    if update {
                        UpdateNoticeRow()
                    }
                    if let error {
                        NoticeRow(symbol: "exclamationmark.triangle.fill", tint: Theme.danger, text: error,
                                  accessibilityPrefix: L("오류", "Error", lang: lang)) {
                            Button(L("닫기", "Dismiss", lang: lang)) { model.dismissError() }
                        }
                    }
                    ForEach(blockers) { BlockerRow(blocker: $0) }
                    if sample {
                        NoticeRow(symbol: "theatermasks", tint: Theme.textSecondary,
                                  text: model.isDemo ? SampleNotice.demoText(lang) : SampleNotice.sampleText(lang),
                                  compact: true) {
                            if !model.isDemo {
                                Button(L("표본 지우기", "Clear Samples", lang: lang)) { model.clearSampleCaptions() }
                                    .help(L("표본 자막만 지웁니다. 실제 통역 자막은 그대로 둡니다.",
                                            "Removes only sample captions; live captions stay.", lang: lang))
                            }
                        }
                        .help(model.isDemo ? SampleNotice.demoHelp(lang) : SampleNotice.sampleHelp(lang))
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

/// 새 버전 업데이트 안내 배너: 원클릭 업데이트 · 진행률 · 검증 · 재시작.
struct UpdateNoticeRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        let updater = model.updater
        switch updater.state {
        case .available(let release):
            NoticeRow(
                symbol: "arrow.down.circle.fill",
                tint: Theme.accent,
                text: L("Maju \(release.version.displayTag) 업데이트가 있습니다.",
                        "Maju \(release.version.displayTag) is available.", lang: lang)
            ) {
                HStack(spacing: 6) {
                    Button(primaryActionTitle(for: updater.capability)) {
                        updater.installUpdate(release)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isDemo)
                    Button(L("릴리스 노트", "Release Notes", lang: lang)) {
                        updater.openReleasePage(release)
                    }
                    .disabled(model.isDemo)
                    Button(L("나중에", "Later", lang: lang)) {
                        updater.dismissBanner()
                    }
                }
            }
        case .downloading(let release, let progress):
            NoticeRow(
                symbol: "arrow.down.circle",
                tint: Theme.accent,
                text: downloadText(release: release, progress: progress)
            ) {
                HStack(spacing: 8) {
                    if let fraction = progress.fraction {
                        ProgressView(value: fraction)
                            .frame(width: 96)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Button(L("취소", "Cancel", lang: lang)) { updater.cancel() }
                }
            }
        case .verifying(let release):
            NoticeRow(
                symbol: "checkmark.shield",
                tint: Theme.accent,
                text: L("Maju \(release.version.displayTag) 서명과 무결성 확인 중…",
                        "Verifying Maju \(release.version.displayTag) signature and integrity…", lang: lang)
            ) {
                ProgressView().controlSize(.small)
            }
        case .installing(let release):
            NoticeRow(
                symbol: "arrow.trianglehead.2.clockwise",
                tint: Theme.accent,
                text: L("Maju \(release.version.displayTag) 설치하고 다시 시작하는 중…",
                        "Installing Maju \(release.version.displayTag) and relaunching…", lang: lang)
            ) {
                ProgressView().controlSize(.small)
            }
        case .openedVerifiedDMG(let release):
            NoticeRow(
                symbol: "externaldrive.badge.checkmark",
                tint: Theme.success,
                text: L("검증된 Maju \(release.version.displayTag) 디스크 이미지를 열었습니다. Maju.app을 응용 프로그램 폴더로 끌어 설치하세요.",
                        "Opened verified Maju \(release.version.displayTag) disk image. Drag Maju.app to Applications to finish.",
                        lang: lang)
            ) {
                Button(L("닫기", "Dismiss", lang: lang)) { updater.dismissBanner() }
            }
        case .failed(let message, let release):
            NoticeRow(
                symbol: "exclamationmark.triangle.fill",
                tint: Theme.danger,
                text: message,
                accessibilityPrefix: L("업데이트 오류", "Update Error", lang: lang)
            ) {
                HStack(spacing: 6) {
                    if let release {
                        Button(L("다시 시도", "Retry", lang: lang)) { updater.installUpdate(release) }
                            .disabled(model.isDemo)
                        Button(L("GitHub에서 받기", "Download", lang: lang)) { updater.openReleasePage(release) }
                            .disabled(model.isDemo)
                    }
                    Button(L("닫기", "Dismiss", lang: lang)) { updater.dismissBanner() }
                }
            }
        case .idle, .checking, .upToDate:
            EmptyView()
        }
    }

    private func primaryActionTitle(for capability: AppUpdater.InstallCapability) -> String {
        switch capability {
        case .automatic:
            L("업데이트 후 재시작", "Update & Relaunch", lang: lang)
        case .openVerifiedDMG:
            L("내려받고 열기", "Download & Open", lang: lang)
        case .manualOnly:
            L("GitHub에서 받기", "Download", lang: lang)
        }
    }

    private func downloadText(release: ReleaseInfo, progress: UpdateDownloadProgress) -> String {
        if let percent = progress.percent, progress.totalBytes > 0 {
            let received = LocalModelInfo.size(progress.receivedBytes)
            let total = LocalModelInfo.size(progress.totalBytes)
            return L("Maju \(release.version.displayTag) 내려받는 중… \(percent)% (\(received) / \(total))",
                     "Downloading Maju \(release.version.displayTag)… \(percent)% (\(received) / \(total))",
                     lang: lang)
        }
        return L("Maju \(release.version.displayTag) 내려받는 중…",
                 "Downloading Maju \(release.version.displayTag)…", lang: lang)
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
    @Environment(\.appLanguage) private var lang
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
        case .model(let m):
            let info = LocalModelInfo(m)
            return L("로컬 음성 인식 모델이 필요합니다: \(info.title(in: lang)) (내려받기 \(info.downloadSize), 한 번만)",
                     "Local speech model required: \(info.title(in: lang)) (\(info.downloadSize) one-time download)",
                     lang: lang)
        case .key:
            return L("이 범위는 Gemini API 키가 필요합니다. 완전 로컬은 키 없이 동작합니다.",
                     "This scope requires a Gemini API key. Fully Local works without a key.", lang: lang)
        case .packs:
            let pair = model.languagePair
            let a = Lang.displayName(pair.first, lang: lang)
            let b = Lang.displayName(pair.second, lang: lang)
            return L("Apple 번역 언어 팩(\(a)·\(b))을 내려받아야 이 Mac에서 번역할 수 있습니다.",
                     "Download Apple Translation language packs (\(a) & \(b)) for on-device translation.",
                     lang: lang)
        case .microphone:
            return L("마이크 권한이 꺼져 있습니다.", "Microphone access is turned off.", lang: lang)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch blocker {
        case .model(let m):
            HStack(spacing: 6) {
                ModelInstallButton(model: m)
                Button(L("다른 모델…", "Other Models…", lang: lang)) {
                    model.settingsTab = .models
                    SettingsWindow.show(using: openSettings)
                }
                .help(L("설정 › 로컬 모델에서 Whisper·Cohere 모델을 비교해 고릅니다",
                        "Compare and choose Whisper or Cohere models in Settings › Local Models", lang: lang))
            }
        case .key:
            Button(L("키 입력…", "Enter Key…", lang: lang)) {
                model.settingsTab = .gemini
                SettingsWindow.show(using: openSettings)
            }
        case .packs: PackDownloadButton()
        case .microphone: Button(L("시스템 설정 열기", "Open System Settings", lang: lang)) { model.openMicrophoneSettings() }
        }
    }
}

/// 로컬 모델 설치 버튼 (실제 설치 상태 표시): 내려받기·진행률·취소·이어받기·다시 시도.
struct ModelInstallButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    let model_: LocalModel

    init(model: LocalModel) { self.model_ = model }

    var body: some View {
        let info = LocalModelInfo(model_)
        let title = info.title(in: lang)
        switch model.modelStates[model_] ?? .unknown {
        case .installed:
            Label(L("설치됨", "Installed", lang: lang), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                .help(L("이 Mac에 있어 인터넷 없이 인식합니다", "Stored on this Mac for offline recognition", lang: lang))
                .accessibilityLabel(L("\(title) 설치됨, 인터넷 없이 사용 가능",
                                      "\(title) installed, available offline", lang: lang))
        case .installing(let p):
            HStack(spacing: 6) {
                if let p, p.totalBytes > 0 {
                    ProgressView(value: p.fraction)
                        .frame(width: 110)
                        .accessibilityLabel(L("\(title) 내려받는 중", "Downloading \(title)", lang: lang))
                        .accessibilityValue(L("\(Int(p.fraction * 100))퍼센트", "\(Int(p.fraction * 100)) percent", lang: lang))
                    Text(p.phase == .finishing ? L("마무리 중…", "Finishing…", lang: lang)
                         : p.phase == .checking ? L("받은 부분 확인 중…", "Verifying partial download…", lang: lang)
                         : "\(LocalModelInfo.size(p.completedBytes)) / \(LocalModelInfo.size(p.totalBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView().controlSize(.small)
                    Text(L("내려받기 준비 중…", "Preparing download…", lang: lang)).foregroundStyle(Theme.textSecondary)
                }
                Button(L("취소", "Cancel", lang: lang)) { model.cancelInstall(model_) }
                    .help(L("받은 부분은 남겨 두고 다음에 이어서 받습니다",
                            "Keeps downloaded data so you can resume later", lang: lang))
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Text(L("실패: \(message)", "Failed: \(message)", lang: lang))
                    .foregroundStyle(Theme.danger).lineLimit(1).help(message)
                Button(resumeTitle) { model.install(model_) }
            }
        case .missing, .unknown:
            Button(resumeTitle) { model.install(model_) }
                .disabled(model.isDemo)
                .help(L("\(title): 고정된 파일을 Hugging Face에서 받아 SHA-256을 확인합니다. 설치 뒤에는 인터넷 없이 동작합니다.",
                        "\(title): Downloads pinned files from Hugging Face and verifies SHA-256. Works offline once installed.",
                        lang: lang))
        }
    }

    private var resumeTitle: String {
        let done = model.resumableBytes[model_] ?? 0
        if done > 0 {
            return L("이어서 받기 (\(LocalModelInfo.size(done)) 받음)",
                     "Resume (\(LocalModelInfo.size(done)) downloaded)", lang: lang)
        }
        return L("내려받기 (\(LocalModelInfo(model_).downloadSize))",
                 "Download (\(LocalModelInfo(model_).downloadSize))", lang: lang)
    }
}

/// Apple 번역 언어 팩 내려받기 — translationTask + prepareTranslation() 로 시스템 다운로드 시트를 띄웁니다.
struct PackDownloadButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang
    @ViewState private var configuration: TranslationSession.Configuration?
    @ViewState private var working = false
    @ViewState private var failed = false
    @ViewState private var downloadingForward = false

    var body: some View {
        HStack(spacing: 6) {
            if working {
                ProgressView().controlSize(.small)
                Text(L("언어 팩 준비 중…", "Preparing language packs…", lang: lang)).foregroundStyle(Theme.textSecondary)
            } else if model.packsReady {
                Label(L("설치됨", "Installed", lang: lang), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
            } else {
                if failed {
                    Text(L("취소되었거나 실패했습니다", "Cancelled or failed", lang: lang))
                        .foregroundStyle(Theme.danger).lineLimit(1)
                }
                Button(L("언어 팩 내려받기", "Download Language Packs", lang: lang)) { begin() }
                    .disabled(model.isDemo || (model.packForward == .unsupported && model.packReverse == .unsupported))
            }
        }
        .translationTask(configuration) { session in
            // 세션은 이 클로저 안에서만 쓰입니다 (시스템이 넘겨준 단일 소유 객체).
            nonisolated(unsafe) let session = session
            do {
                try await session.prepareTranslation()
                failed = false
            } catch {
                failed = true
            }
            await model.refreshPacks()
            // first→second 다음 second→first 도 확인.
            let pair = model.languagePair
            if downloadingForward, model.packReverse == .downloadable {
                downloadingForward = false
                configuration = Self.config(pair.second, pair.first)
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
        failed = false
        let pair = model.languagePair
        let needForward = !model.packForward.isInstalled
        downloadingForward = needForward
        let next = needForward ? Self.config(pair.first, pair.second) : Self.config(pair.second, pair.first)
        if configuration?.source == next.source, configuration?.target == next.target {
            configuration?.invalidate() // 같은 쌍을 다시 요청
        } else {
            configuration = next
        }
    }
}
