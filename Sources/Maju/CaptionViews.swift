import MajuCore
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
    /// 말한 쪽: "영어" / "한국어"
    let speaker: String
    /// "영어 → 한국어"
    let direction: String
    /// 번역 또는 자리 표시 문구.
    let translation: String
    let isPlaceholder: Bool
    /// 원문 뒤에 붙는 상태 문구 (없으면 nil). 자리를 바꾸지 않도록 늘 원문 뒤에만 붙습니다.
    let stateLabel: String?
    let correctionCount: Int
    let isCheckingCorrection: Bool
    private let lang: AppLanguage

    init(_ c: Caption, lang: AppLanguage = AppLanguage.active) {
        self.lang = lang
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
        speaker = Lang.displayName(c.sourceLanguage, lang: lang)
        direction = "\(Lang.displayName(c.sourceLanguage, lang: lang)) → \(Lang.displayName(c.targetLanguage, lang: lang))"
        if let failure {
            translation = lang.t("번역하지 못했습니다 (\(failure))", "Translation failed (\(failure))")
            isPlaceholder = true
        } else if c.translation.isEmpty {
            translation = lang.t("번역 중…", "Translating…")
            isPlaceholder = true
        } else {
            translation = c.translation
            isPlaceholder = false
        }
        stateLabel = switch stage {
        case .listening: lang.t("인식 중", "Listening")
        case .translating: c.translation.isEmpty ? nil : lang.t("번역 갱신 중", "Updating translation")
        case .final, .failed: nil
        }
        correctionCount = c.correctionState == .applied ? c.corrections.count : 0
        isCheckingCorrection = c.correctionState == .checking
    }

    /// VoiceOver 용 한 문장.
    var accessibilitySummary: String {
        var parts = [direction, translation]
        if let stateLabel { parts.append(stateLabel) }
        if correctionCount > 0 {
            parts.append(lang.t("사전 교정 \(correctionCount)건",
                                "\(correctionCount) dictionary \(correctionCount == 1 ? "correction" : "corrections")"))
        }
        if isCheckingCorrection { parts.append(lang.t("교정 확인 중", "Checking corrections")) }
        return parts.joined(separator: ", ")
    }
}

/// 말한 쪽 표시("영어", "한국어")를 어디에 둘지.
enum SpeakerPlacement: Equatable {
    /// 넓은 창: 왼쪽 여백 열. 이어 말한 자막은 빈 열로 정렬만 맞춥니다.
    case margin(shown: Bool)
    /// 좁은 창: 말하는 쪽이 바뀔 때만 번역 위에.
    case above(shown: Bool)
    /// 자막 창·메뉴 막대 창: 원문 앞에 짧게.
    case inline
}

/// 한 자막: 번역(크게, 주된 글자) → 원문(작게, 보조색). 말한 쪽은 대화 차례를 묶는 데만 씁니다.
/// - 인식 중: 번역이 보조색이고 원문 뒤에 강조색(링크색) "인식 중…"이 붙습니다. 글자 크기와 배치는 최종이 되어도 그대로입니다.
/// - 교정: 바뀐 단어는 링크색 밑줄(눌러서 전/후 보기), 원문 뒤에 "교정 N건" 버튼.
/// - 실패: 빨간 기호와 문구. 앞서 받은 중간 번역을 최종처럼 보이지 않습니다.
struct CaptionRow: View {
    let caption: Caption
    var translationSize: CGFloat = 28
    var sourceSize: CGFloat = 15
    var speaker: SpeakerPlacement = .above(shown: true)
    /// 자막 창의 이전 자막: 글자색만 보조색으로 (흐리게 하지 않음).
    var recedes = false
    var showsSource = true
    var translationLineLimit: Int?
    /// 번역문 글자를 끌어 고를 수 있는지. 자막 창은 끌면 창이 움직이므로 끄고, 복사는 오른쪽 클릭 메뉴로 합니다.
    var selectable = true

    @Environment(\.captionInk) private var ink
    @Environment(\.appLanguage) private var lang
    @ViewState private var showingCorrections = false

    var body: some View {
        let p = CaptionPresentation(caption, lang: lang)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if case .margin(let shown) = speaker {
                Group {
                    if shown {
                        speakerLabel(p)
                    } else {
                        Color.clear.frame(height: 1).accessibilityHidden(true)
                    }
                }
                .frame(width: lang == .en ? 76 : CaptionMetrics.speakerColumn, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: max(4, sourceSize * 0.38)) {
                if case .above(true) = speaker {
                    speakerLabel(p)
                        .padding(.bottom, 2)
                }
                translationText(p)
                if showsSource { sourceLine(p) }
            }
        }
        .contextMenu {
            Button(L("번역 복사", "Copy Translation", lang: lang)) { copy(caption.translation) }
                .disabled(caption.translation.isEmpty)
            Button(L("원문 복사", "Copy Original", lang: lang)) { copy(caption.source) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(p.accessibilitySummary)
    }

    private var labelSize: CGFloat { CaptionMetrics.labelSize(source: sourceSize) }

    private func speakerLabel(_ p: CaptionPresentation) -> some View {
        Text(p.speaker)
            .font(.system(size: labelSize, weight: .semibold))
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func translationText(_ p: CaptionPresentation) -> some View {
        let failed: Bool = if case .failed = p.stage { true } else { false }
        let color: Color = if failed {
            ink.danger
        } else if p.isPlaceholder || recedes || p.stage == .listening {
            ink.secondary
        } else {
            ink.text
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: translationSize * 0.7))
                    .foregroundStyle(ink.danger)
                    .accessibilityHidden(true)
            }
            Text(p.translation)
                .font(.system(size: translationSize, weight: .medium))
                .lineSpacing(CaptionMetrics.lineSpacing(translationSize))
                .foregroundStyle(color)
                .lineLimit(translationLineLimit)
                .captionTextSelection(selectable)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sourceLine(_ p: CaptionPresentation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if speaker == .inline {
                speakerLabel(p)
            }
            Text(sourceWithState(p))
                .font(.system(size: sourceSize))
                .foregroundStyle(ink.secondary)
                .lineSpacing(CaptionMetrics.lineSpacing(sourceSize) * 0.6)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "maju-fix" else { return .discarded }
                    showingCorrections = true
                    return .handled
                })
            if p.isCheckingCorrection {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(L("교정 확인 중", "Checking…", lang: lang))
                }
                .font(.system(size: labelSize))
                .foregroundStyle(ink.secondary)
                .fixedSize()
                .help(L("Gemini 교정 확인 중 (그동안 원문을 그대로 둡니다)",
                        "Checking Gemini corrections (keeping original text in the meantime)", lang: lang))
            }
            if p.correctionCount > 0 {
                Button { showingCorrections = true } label: {
                    Label(L("교정 \(p.correctionCount)건",
                            "\(p.correctionCount) \(p.correctionCount == 1 ? "fix" : "fixes")", lang: lang),
                          systemImage: "checkmark.seal")
                        .font(.system(size: labelSize, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(ink.accent)
                .fixedSize()
                .help(L("사전 교정 전/후 보기", "View before and after correction", lang: lang))
                .accessibilityLabel(L("사전 교정 \(p.correctionCount)건, 교정 전후 보기",
                                      "\(p.correctionCount) dictionary \(p.correctionCount == 1 ? "correction" : "corrections"), view before and after",
                                      lang: lang))
                .popover(isPresented: $showingCorrections, arrowEdge: .bottom) {
                    CorrectionDetail(records: caption.corrections)
                }
            }
        }
    }

    /// 원문(교정된 단어는 강조색 밑줄 링크) + 상태 문구. 한 덩어리로 줄바꿈되어 상태가 늘 끝에 붙습니다.
    private func sourceWithState(_ p: CaptionPresentation) -> AttributedString {
        var out = AttributedString()
        for segment in caption.segments {
            switch segment {
            case .text(let s):
                out += AttributedString(s)
            case .corrected(let s, let id):
                var a = AttributedString(s)
                a.link = URL(string: "maju-fix://\(id.uuidString)")
                a.underlineStyle = .single
                a.foregroundColor = ink.accent
                out += a
            }
        }
        if let state = p.stateLabel {
            var tag = AttributedString("  \(state)…")
            tag.font = .system(size: labelSize, weight: .semibold)
            tag.foregroundColor = ink.accent
            out += tag
        }
        return out
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private extension View {
    @ViewBuilder func captionTextSelection(_ enabled: Bool) -> some View {
        if enabled { textSelection(.enabled) } else { self }
    }
}

/// 사전 교정 전/후 (단어와 번역).
struct CorrectionDetail: View {
    let records: [CorrectionRecord]
    @Environment(\.appLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("사전 교정", "Dictionary Correction", lang: lang)).font(.headline)
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(record.original).strikethrough().foregroundStyle(Theme.textSecondary)
                        Image(systemName: "arrow.right").foregroundStyle(Theme.textSecondary)
                            .accessibilityLabel(L("에서", "to", lang: lang))
                        Text(record.replacement).fontWeight(.semibold).foregroundStyle(Theme.accentText)
                        if record.occurrences > 1 {
                            Text(L("\(record.occurrences)곳", "\(record.occurrences)×", lang: lang))
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            Text(L("교정 전 번역", "Before", lang: lang)).foregroundStyle(Theme.textSecondary)
                            Text(record.translationBefore.isEmpty ? "—" : record.translationBefore)
                        }
                        GridRow {
                            Text(L("교정 후 번역", "After", lang: lang)).foregroundStyle(Theme.textSecondary)
                            Text(record.translationAfter)
                        }
                    }
                    .textSelection(.enabled)
                }
            }
            Text(L("Gemini가 사전 후보 중에서 고른 표준형입니다. 일치한 부분만 바꾸고 이 Mac에서 다시 번역했습니다.",
                   "Canonical form chosen by Gemini from your dictionary candidates. Only matching words were updated and retranslated on this Mac.",
                   lang: lang))
                .font(.callout)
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
/// 따라가지 않는 동안에는 "최신 자막으로" 유리 버튼(⌘↓)이 내용 위에 뜹니다. 메인 창과 자막 창이 같이 씁니다.
struct FollowingScrollView<Content: View>: View {
    var startAtTop = false
    var showsReturnButton = true
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var lang
    @ViewState private var position = ScrollPosition(edge: .bottom)
    @ViewState private var following = true

    var body: some View {
        ScrollView {
            content
        }
        .scrollPosition($position)
        // 짧은 내용은 위에서부터 채웁니다 (자막 창에서 아래에 붙이면 창을 키울수록 이전 번역 줄과 멀어졌음).
        .defaultScrollAnchor(.top, for: .alignment)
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
        .overlay(alignment: .bottom) {
            if showsReturnButton, !following {
                Button {
                    following = true
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { position.scrollTo(edge: .bottom) }
                } label: {
                    Label(L("최신 자막으로", "Latest Captions", lang: lang), systemImage: "arrow.down")
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .keyboardShortcut(.downArrow, modifiers: [.command])
                .padding(12)
                .help(L("새 자막을 다시 따라갑니다 (⌘↓)", "Follow new captions again (⌘↓)", lang: lang))
            }
        }
    }
}

/// 메인 창 자막 목록. 같은 사람이 이어 말한 자막은 가깝게 묶고, 말하는 쪽이 바뀌면 간격을 넓히고 말한 쪽을 표시합니다.
struct CaptionList: View {
    @Environment(AppModel.self) private var model
    let width: CGFloat

    var body: some View {
        let captions = model.session.store.captions
        let layout = LayoutClass.forWidth(width)
        let tSize = CaptionMetrics.translationSize(width: width, scale: model.captionScale)
        let sSize = CaptionMetrics.sourceSize(translation: tSize)
        let gutter: CGFloat = layout == .compact ? 20 : 32
        FollowingScrollView(startAtTop: model.options.demo?.startScrolledUp == true,
                            showsReturnButton: !captions.isEmpty) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(captions.enumerated()), id: \.element.id) { index, caption in
                    let turnStart = index == 0 || captions[index - 1].sourceLanguage != caption.sourceLanguage
                    CaptionRow(caption: caption, translationSize: tSize, sourceSize: sSize,
                               speaker: layout == .compact ? .above(shown: turnStart) : .margin(shown: turnStart))
                        .padding(.top, index == 0 ? 0
                                 : (turnStart ? CaptionMetrics.turnSpacing(tSize) : CaptionMetrics.groupSpacing(tSize)))
                        .id(caption.id)
                }
            }
            .frame(maxWidth: CaptionMetrics.readingWidth, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if captions.isEmpty { EmptyCaptions() }
        }
        .background(Theme.readingSurface)
    }
}

/// 자막이 없을 때: 지금 상태에서 할 일만 짧게 적습니다 (시스템 빈 화면 구성).
struct EmptyCaptions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appLanguage) private var lang

    var body: some View {
        ContentUnavailableView {
            Label(model.isRunning
                  ? L("듣고 있습니다", "Listening", lang: lang)
                  : L("통역 시작(⌘↩)을 누른 뒤 말하세요", "Press Start (⌘↩) and begin speaking", lang: lang),
                  systemImage: model.isRunning ? "waveform" : "person.2.wave.2")
        } description: {
            Text(Self.hint(model.session.direction, pair: model.languagePair, lang: lang))
            if !model.isRunning {
                Text(L("대화 내용과 오디오는 저장하지 않습니다.", "Transcripts and audio are never saved.", lang: lang))
            }
        }
    }

    static func hint(_ d: Direction, pair: LanguagePair = .defaultPair, lang: AppLanguage = AppLanguage.active) -> String {
        let a = Lang.displayName(pair.first, lang: lang)
        let b = Lang.displayName(pair.second, lang: lang)
        switch d {
        case .auto:
            return lang.t("자동 감지: \(a)와(과) \(b)를 모두 듣고 상대 언어로 번역합니다.",
                          "Auto-detect: listens to both \(a) and \(b) and translates into the other language.")
        case .enToKo:
            return lang.t("\(a)로 말하면 \(b)로 번역합니다.", "Speak in \(a) to translate into \(b).")
        case .koToEn:
            return lang.t("\(b)로 말하면 \(a)로 번역합니다.", "Speak in \(b) to translate into \(a).")
        }
    }
}
