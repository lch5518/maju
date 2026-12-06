import MaruCore
import SwiftUI

/// 자막 한 줄을 화면에 어떻게 보일지 (테스트 가능한 순수 값).
struct CaptionPresentation: Equatable {
    enum Stage: Equatable {
        /// 인식 중 (중간 결과). 같은 줄이 계속 갱신됩니다.
        case listening
        /// 최종 원문, 번역 대기 중 (교정 뒤 재번역 포함).
        case translating
        /// 최종 원문과 그 번역.
        case final
        /// 번역 실패. 이전 번역을 최종처럼 보이지 않게 실패 문구를 보입니다.
        case failed(String)
    }

    let stage: Stage
    /// "영어 → 한국어"
    let direction: String
    /// 번역 또는 자리 표시 문구.
    let translation: String
    let isPlaceholder: Bool
    /// 원문 뒤에 붙는 상태 문구 (없으면 nil). 자리를 바꾸지 않도록 늘 원문 뒤에만 붙습니다.
    let stateLabel: String?
    let correctionCount: Int
    let isCheckingCorrection: Bool

    init(_ c: Caption) {
        let failure: String? = if case .failed(let m) = c.translationStatus { m } else { nil }
        if !c.isFinal {
            stage = .listening
        } else if let failure {
            stage = .failed(failure)
        } else if c.translation.isEmpty || !c.isTranslationCurrent {
            stage = .translating
        } else {
            stage = .final
        }
        direction = "\(Lang.displayName(c.sourceLanguage)) → \(Lang.displayName(c.targetLanguage))"
        if let failure {
            translation = "번역하지 못했습니다 (\(failure))"
            isPlaceholder = true
        } else if c.translation.isEmpty {
            translation = "번역 중…"
            isPlaceholder = true
        } else {
            translation = c.translation
            isPlaceholder = false
        }
        stateLabel = switch stage {
        case .listening: "인식 중"
        case .translating: c.translation.isEmpty ? nil : "번역 갱신 중"
        case .final, .failed: nil
        }
        correctionCount = c.correctionState == .applied ? c.corrections.count : 0
        isCheckingCorrection = c.correctionState == .checking
    }

    /// VoiceOver 용 한 문장.
    var accessibilitySummary: String {
        var parts = [direction, translation]
        if let stateLabel { parts.append(stateLabel) }
        if correctionCount > 0 { parts.append("사전 교정 \(correctionCount)건") }
        if isCheckingCorrection { parts.append("교정 확인 중") }
        return parts.joined(separator: ", ")
    }
}

/// 자막 색. 메인 창은 밝은/어두운 모양을 따르고, 항상 위 자막 창은 늘 어두운 바탕을 씁니다.
struct CaptionPalette {
    var text: Color
    var secondary: Color
    var english: Color
    var korean: Color
    var correction: Color
    var danger: Color

    static let standard = CaptionPalette(text: Theme.text, secondary: Theme.textSecondary,
                                         english: Theme.english, korean: Theme.korean,
                                         correction: Theme.correction, danger: Theme.danger)
    /// 검은 반투명 바탕(약 #141414) 위 고정 색. 모두 7:1 이상.
    static let overlay = CaptionPalette(text: .white, secondary: Color(white: 0.8),
                                        english: Color(red: 0.55, green: 0.70, blue: 1.0),
                                        korean: Color(red: 0.36, green: 0.86, blue: 0.70),
                                        correction: Color(red: 1.0, green: 0.74, blue: 0.35),
                                        danger: Color(red: 1.0, green: 0.55, blue: 0.5))

    func language(_ code: String) -> Color { code == Lang.korean ? korean : english }
}

/// 한 자막: 번역은 크게, 원문은 작게. 왼쪽 막대와 "영어 → 한국어" 표시는 말한 쪽 언어입니다.
/// 인식 중이면 막대가 속이 빈 모양이 되고 원문 뒤에 "인식 중"이 붙습니다. 글자 크기와 배치는 최종이 되어도 그대로입니다.
struct CaptionRow: View {
    let caption: Caption
    var translationSize: CGFloat = 28
    var sourceSize: CGFloat = 15
    var palette: CaptionPalette = .standard
    /// 이전 자막을 덜 두드러지게 (글자색만 보조색으로, 흐리게 하지 않음).
    var recedes = false
    var showsSource = true
    var translationLineLimit: Int?

    @ViewState private var showingCorrections = false

    var body: some View {
        let p = CaptionPresentation(caption)
        HStack(alignment: .top, spacing: 12) {
            languageBar(p)
            VStack(alignment: .leading, spacing: max(4, sourceSize * 0.35)) {
                translationText(p)
                if showsSource { sourceLine(p) }
            }
        }
        .contextMenu {
            Button("번역 복사") { copy(caption.translation) }
                .disabled(caption.translation.isEmpty)
            Button("원문 복사") { copy(caption.source) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(p.accessibilitySummary)
    }

    private func languageBar(_ p: CaptionPresentation) -> some View {
        let color = palette.language(caption.sourceLanguage)
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(p.stage == .listening ? Color.clear : color)
            .overlay {
                if p.stage == .listening {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
            }
            .frame(width: 4)
            .padding(.vertical, 3)
            .accessibilityHidden(true)
    }

    private func translationText(_ p: CaptionPresentation) -> some View {
        let color: Color = if p.isPlaceholder {
            if case .failed = p.stage { palette.danger } else { palette.secondary }
        } else if recedes {
            palette.secondary
        } else {
            palette.text
        }
        return Text(p.translation)
            .font(.system(size: translationSize, weight: .semibold))
            .lineSpacing(CaptionMetrics.lineSpacing(translationSize))
            .foregroundStyle(color)
            .opacity(p.stage == .listening && !p.isPlaceholder ? 0.86 : 1)
            .lineLimit(translationLineLimit)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sourceLine(_ p: CaptionPresentation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(p.direction)
                .font(.system(size: max(11, sourceSize * 0.8), weight: .semibold))
                .foregroundStyle(palette.language(caption.sourceLanguage))
                .fixedSize()
            Text(sourceWithState(p))
                .font(.system(size: sourceSize))
                .foregroundStyle(palette.secondary)
                .lineSpacing(CaptionMetrics.lineSpacing(sourceSize) * 0.6)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "maru-fix" else { return .discarded }
                    showingCorrections = true
                    return .handled
                })
            if p.isCheckingCorrection {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("교정 확인 중")
                }
                .font(.system(size: max(11, sourceSize * 0.8)))
                .foregroundStyle(palette.secondary)
                .fixedSize()
                .help("Gemini 교정 확인 중 (그동안 원문을 그대로 둡니다)")
            }
            if p.correctionCount > 0 {
                Button { showingCorrections = true } label: {
                    Label("교정 \(p.correctionCount)건", systemImage: "checkmark.seal.fill")
                        .font(.system(size: max(11, sourceSize * 0.8), weight: .semibold))
                        .foregroundStyle(palette.correction)
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help("사전 교정 전/후 보기")
                .accessibilityLabel("사전 교정 \(p.correctionCount)건, 교정 전후 보기")
                .popover(isPresented: $showingCorrections, arrowEdge: .bottom) {
                    CorrectionDetail(records: caption.corrections)
                }
            }
        }
    }

    /// 원문(교정된 단어는 밑줄·강조색 링크) + 상태 문구. 한 덩어리로 줄바꿈되어 상태가 늘 끝에 붙습니다.
    private func sourceWithState(_ p: CaptionPresentation) -> AttributedString {
        var out = AttributedString()
        for segment in caption.segments {
            switch segment {
            case .text(let s):
                out += AttributedString(s)
            case .corrected(let s, let id):
                var a = AttributedString(s)
                a.link = URL(string: "maru-fix://\(id.uuidString)")
                a.underlineStyle = .single
                a.foregroundColor = palette.correction
                out += a
            }
        }
        if let state = p.stateLabel {
            var tag = AttributedString("  · \(state)…")
            tag.font = .system(size: max(11, sourceSize * 0.8), weight: .medium)
            out += tag
        }
        return out
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// 사전 교정 전/후 (단어와 번역).
struct CorrectionDetail: View {
    let records: [CorrectionRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("사전 교정").font(.headline)
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(record.original).strikethrough().foregroundStyle(Theme.textSecondary)
                        Image(systemName: "arrow.right").foregroundStyle(Theme.textSecondary)
                            .accessibilityLabel("에서")
                        Text(record.replacement).fontWeight(.semibold).foregroundStyle(Theme.correction)
                        if record.occurrences > 1 {
                            Text("\(record.occurrences)곳").font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            Text("교정 전 번역").font(.caption).foregroundStyle(Theme.textSecondary)
                            Text(record.translationBefore.isEmpty ? "—" : record.translationBefore)
                        }
                        GridRow {
                            Text("교정 후 번역").font(.caption).foregroundStyle(Theme.textSecondary)
                            Text(record.translationAfter)
                        }
                    }
                    .textSelection(.enabled)
                }
            }
            Text("Gemini 가 사전 후보 중에서 고른 표준형입니다. 일치한 부분만 바꾸고 이 Mac 에서 다시 번역했습니다.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 380)
    }
}

/// 자막 목록 스크롤 따라가기 규칙 (테스트 가능한 순수 값).
/// - 내용 높이나 창 높이가 바뀐 경우(새 자막, 인식 중 줄이 길어짐, 창 크기 조절)는 따라가기 상태를 바꾸지 않고,
///   따라가는 중이면 맨 아래로 다시 붙입니다.
/// - 내용과 창 높이가 그대로인데 위치만 바뀐 경우는 읽는 사람이 스크롤한 것이므로 맨 아래인지로 따라가기를 정합니다.
struct ScrollFollow: Equatable {
    struct Metrics: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var container: CGFloat
        /// 맨 아래에서 이만큼 안이면 맨 아래로 봅니다.
        static let tolerance: CGFloat = 48
        var atBottom: Bool { offset + container >= content - Self.tolerance }
    }

    var following: Bool
    var scrollToBottom: Bool

    static func next(following: Bool, old: Metrics, new: Metrics) -> ScrollFollow {
        if old.content == new.content, old.container == new.container {
            return ScrollFollow(following: new.atBottom, scrollToBottom: false)
        }
        return ScrollFollow(following: following, scrollToBottom: following)
    }
}

/// 맨 아래를 보고 있으면 새 내용을 따라가고, 위로 올려 읽는 중이면 끌어내리지 않는 스크롤 영역.
/// 따라가지 않는 동안에는 "최신 자막으로" 버튼(⌘↓)을 보여 줍니다. 메인 창과 자막 창이 같이 씁니다.
struct FollowingScrollView<Content: View>: View {
    var startAtTop = false
    /// 내용이 짧을 때 아래에 붙일지 (자막 창). 메인 창은 위에서부터 채웁니다.
    var shortContentAtBottom = false
    var buttonFill: Color = Theme.text
    var buttonForeground: Color = Theme.readingSurface
    var showsReturnButton = true
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var position = ScrollPosition(edge: .bottom)
    @ViewState private var following = true

    var body: some View {
        ScrollView {
            content
        }
        .scrollPosition($position)
        .defaultScrollAnchor(shortContentAtBottom ? .bottom : .top, for: .alignment)
        .onScrollGeometryChange(for: ScrollFollow.Metrics.self) { geo in
            ScrollFollow.Metrics(offset: geo.contentOffset.y, content: geo.contentSize.height,
                                 container: geo.containerSize.height)
        } action: { old, new in
            let next = ScrollFollow.next(following: following, old: old, new: new)
            following = next.following
            if next.scrollToBottom { position.scrollTo(edge: .bottom) }
        }
        .onAppear {
            if startAtTop {
                following = false
                position.scrollTo(edge: .top)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsReturnButton, !following {
                Button {
                    following = true
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { position.scrollTo(edge: .bottom) }
                } label: {
                    Label("최신 자막으로", systemImage: "arrow.down")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                }
                .buttonStyle(FilledButtonStyle(fill: buttonFill, foreground: buttonForeground, radius: 15))
                .keyboardShortcut(.downArrow, modifiers: [.command])
                .padding(12)
                .help("새 자막을 다시 따라갑니다 (⌘↓)")
            }
        }
    }
}

/// 메인 창 자막 목록.
struct CaptionList: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat

    var body: some View {
        let captions = model.session.store.captions
        let tSize = CaptionMetrics.translationSize(width: width, scale: model.captionScale)
        let sSize = CaptionMetrics.sourceSize(translation: tSize)
        let gutter: CGFloat = width < 600 ? 16 : 28
        FollowingScrollView(startAtTop: model.options.demo?.startScrolledUp == true,
                            showsReturnButton: !captions.isEmpty) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(captions) { caption in
                    CaptionRow(caption: caption, translationSize: tSize, sourceSize: sSize)
                        .padding(.vertical, max(10, tSize * 0.42))
                        .id(caption.id)
                    if caption.id != captions.last?.id {
                        Rectangle().fill(Theme.separator).frame(height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: CaptionMetrics.readingWidth, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.top, 8)
            .padding(.bottom, 56)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if captions.isEmpty { EmptyCaptions() }
        }
        .background(Theme.readingSurface)
    }
}

/// 자막이 없을 때: 지금 상태에서 할 일만 짧게 적습니다.
struct EmptyCaptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: model.isRunning ? "waveform" : "person.2.wave.2")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            Text(model.isRunning ? "듣고 있습니다" : "통역 시작(⌘↩)을 누른 뒤 말하세요")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text(Self.hint(model.session.direction))
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
            if !model.isRunning {
                Text("번역은 크게, 원문은 작게 표시합니다 · 대화 내용과 오디오는 저장하지 않습니다")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }

    static func hint(_ d: Direction) -> String {
        switch d {
        case .auto: "자동 감지: 영어와 한국어를 모두 듣고 상대 언어로 번역합니다"
        case .enToKo: "영어로 말하면 한국어로 번역합니다"
        case .koToEn: "한국어로 말하면 영어로 번역합니다"
        }
    }
}
