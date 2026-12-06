import LocalKit
import MaruCore
import MaruEngines
import SwiftUI
import Translation

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)
            controls
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            LabeledControl(title: "마이크") { MicrophoneRow() }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            ScopeCard()
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            BlockerBanners()
                .padding(.horizontal, 20)
            if let error = model.session.errorMessage {
                ErrorBanner(message: error) { model.session.dismissError() }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            Divider()
            CaptionList()
            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        }
        .background(.background)
        .task { await model.refreshPacks() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshModels()
            model.refreshDevices()
            Task { await model.refreshPacks() }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("마루")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text("영어 ↔ 한국어 대면 통역")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            statusPill
            Spacer()
            Button {
                openWindow(id: WindowID.captions)
            } label: {
                Label("자막 창", systemImage: "pip.enter")
            }
            .help("항상 위에 떠 있는 자막 창 열기 (⇧⌘K)")
            SettingsLink {
                Label("설정", systemImage: "gearshape")
            }
            StartStopButton()
        }
    }

    private var statusPill: some View {
        let s = model.session
        return Group {
            switch s.phase {
            case .running:
                Pill(text: s.status ?? "통역 중", symbol: "circle.fill", tint: Theme.live)
            case .starting:
                Pill(text: s.status ?? "시작 중…", symbol: "hourglass", tint: .orange)
            case .stopping:
                Pill(text: "정지 중…", symbol: "hourglass", tint: .secondary)
            case .idle:
                Pill(text: "대기", symbol: "pause.circle", tint: .secondary)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 18) {
            LabeledControl(title: "처리") { ModePicker() }
            LabeledControl(title: "교정") { DecisionToggle() }
            LabeledControl(title: "방향") { DirectionPicker() }
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.secondary)
            Text("대화 내용·오디오는 저장하지 않습니다 · 앱을 닫으면 사라집니다")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if model.session.corrections.inFlightCount > 0 {
                Pill(text: "교정 확인 \(model.session.corrections.inFlightCount)건", symbol: "ellipsis", tint: Theme.correction)
            }
            if model.session.corrections.appliedCount > 0 {
                Pill(text: "교정 \(model.session.corrections.appliedCount)건", symbol: "checkmark.seal", tint: Theme.correction)
            }
            Button("자막 지우기") { model.session.clearCaptions() }
                .disabled(model.session.store.captions.isEmpty)
        }
    }
}

struct LabeledControl<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            content
        }
    }
}

struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("닫기", action: dismiss).buttonStyle(.borderless)
        }
        .padding(10)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// 시작 전에 필요한 준비 (모델·키·언어 팩·마이크 권한) — 실제 상태 기준.
struct BlockerBanners: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let blockers = model.blockers
        if !blockers.isEmpty {
            VStack(spacing: 6) {
                ForEach(blockers) { b in
                    row(b)
                }
            }
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private func row(_ b: AppModel.Blocker) -> some View {
        HStack(spacing: 10) {
            switch b {
            case .model(let m):
                Image(systemName: "cpu").foregroundStyle(.orange)
                Text("로컬 모델이 필요합니다: \(LocalModelInfo(m).title)")
                Spacer()
                ModelInstallButton(model: m)
            case .key:
                Image(systemName: "key").foregroundStyle(.orange)
                Text("이 범위는 Gemini API 키가 필요합니다. 로컬 전용(①)은 키 없이 동작합니다.")
                Spacer()
                SettingsLink { Text("키 입력…") }
            case .packs:
                Image(systemName: "character.bubble").foregroundStyle(.orange)
                Text("Apple 번역 언어 팩(영어·한국어)을 내려받아야 이 Mac 에서 번역할 수 있습니다.")
                Spacer()
                PackDownloadButton()
            case .microphone:
                Image(systemName: "mic.slash").foregroundStyle(.red)
                Text("마이크 권한이 꺼져 있습니다.")
                Spacer()
                Button("시스템 설정 열기") { model.openMicrophoneSettings() }
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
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
            Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("내려받는 중…").foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Text("실패: \(message)").foregroundStyle(.red).lineLimit(1).help(message)
                Button("다시 시도") { model.install(model_) }
            }
        case .missing, .unknown:
            Button("내려받기") { model.install(model_) }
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
                Text("언어 팩 준비 중…").foregroundStyle(.secondary)
            } else if model.packsReady {
                Label("설치됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                if let failure { Text(failure).foregroundStyle(.red).lineLimit(1) }
                Button("언어 팩 내려받기") { begin() }
                    .disabled(model.packEnKo == .unsupported && model.packKoEn == .unsupported)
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
