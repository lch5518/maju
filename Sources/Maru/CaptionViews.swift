import MaruCore
import SwiftUI

/// 한 자막: 번역은 크게, 원문은 작게. 교정된 단어는 눌러서 전/후를 볼 수 있습니다.
struct CaptionRow: View {
    let caption: Caption
    var translationSize: CGFloat = 26
    var sourceSize: CGFloat = 14
    var onDark = false

    @ViewState private var selected: CorrectionRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            translationText
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Lang.shortName(caption.sourceLanguage))→\(Lang.shortName(caption.targetLanguage))")
                    .font(.system(size: max(9, sourceSize - 4), weight: .semibold, design: .rounded))
                    .foregroundStyle(onDark ? .white.opacity(0.55) : .secondary)
                sourceText
                    .popover(item: $selected, arrowEdge: .bottom) { record in
                        CorrectionDetail(record: record)
                    }
                stateBadge
            }
        }
        .padding(.vertical, 6)
        .opacity(caption.isFinal ? 1 : 0.78)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var translationText: some View {
        // 번역 실패 시 이전(중간 결과) 번역을 최종처럼 보이지 않게 실패 문구를 표시합니다.
        let failed: Bool = if case .failed = caption.translationStatus { true } else { false }
        let showPlaceholder = caption.translation.isEmpty || failed
        let text = showPlaceholder ? placeholder : caption.translation
        Text(text)
            .font(.system(size: translationSize, weight: .semibold))
            .foregroundStyle(showPlaceholder ? AnyShapeStyle(.tertiary)
                             : (onDark ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(caption.isTranslationCurrent || showPlaceholder ? 1 : 0.6) // 최신 원문 번역 대기 중
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.15), value: caption.translation)
    }

    private var placeholder: String {
        switch caption.translationStatus {
        case .failed(let message): "(\(message))"
        default: "…"
        }
    }

    private var sourceText: some View {
        Text(attributedSource)
            .font(.system(size: sourceSize))
            .foregroundStyle(onDark ? .white.opacity(0.75) : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "maru-fix", let host = url.host(),
                      let id = UUID(uuidString: host), let record = caption.correction(id) else {
                    return .discarded
                }
                selected = record
                return .handled
            })
    }

    private var attributedSource: AttributedString {
        var out = AttributedString()
        for segment in caption.segments {
            switch segment {
            case .text(let s):
                out += AttributedString(s)
            case .corrected(let s, let id):
                var a = AttributedString(s)
                a.link = URL(string: "maru-fix://\(id.uuidString)")
                a.underlineStyle = .single
                a.foregroundColor = Theme.correction
                out += a
            }
        }
        return out
    }

    @ViewBuilder
    private var stateBadge: some View {
        switch caption.correctionState {
        case .checking:
            ProgressView().controlSize(.mini)
                .help("Gemini 교정 확인 중 (원문 유지 중)")
        case .applied:
            Image(systemName: "checkmark.seal.fill")
                .imageScale(.small)
                .foregroundStyle(Theme.correction)
                .help("사전 교정 적용됨 — 밑줄 단어를 누르면 전/후를 볼 수 있습니다")
        default:
            EmptyView()
        }
        if !caption.isFinal {
            Text("인식 중")
                .font(.system(size: max(9, sourceSize - 4)))
                .foregroundStyle(onDark ? .white.opacity(0.5) : .secondary)
        }
    }
}

struct CorrectionDetail: View {
    let record: CorrectionRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("사전 교정").font(.headline)
            HStack(spacing: 8) {
                Text(record.original).strikethrough().foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                Text(record.replacement).fontWeight(.semibold).foregroundStyle(Theme.correction)
                if record.occurrences > 1 {
                    Text("\(record.occurrences)곳").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("교정 전 번역").font(.caption).foregroundStyle(.secondary)
                Text(record.translationBefore.isEmpty ? "—" : record.translationBefore)
                Text("교정 후 번역 (이 Mac 에서 재번역)").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                Text(record.translationAfter)
            }
            .textSelection(.enabled)
            Text("Gemini 가 사전 후보 중에서 고른 표준형입니다. 일치한 부분만 바꿨습니다.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 340)
    }
}

/// 메인 창 자막 목록 (자동으로 마지막으로 스크롤).
struct CaptionList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let captions = model.session.store.captions
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(captions) { caption in
                        CaptionRow(caption: caption)
                            .id(caption.id)
                        Divider().opacity(0.4)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .overlay {
                if captions.isEmpty { EmptyCaptions() }
            }
            .onChange(of: captions.last?.source) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: captions.count) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }
}

struct EmptyCaptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: model.isRunning ? "waveform" : "person.2.wave.2")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
                .symbolEffect(.variableColor.iterative, isActive: model.isRunning)
            Text(model.isRunning ? "듣고 있습니다. 말씀하세요." : "마주 보고 말하면 영어↔한국어로 통역합니다.")
                .font(.title3)
                .foregroundStyle(.secondary)
            if !model.isRunning {
                Text("⌘↩ 로 시작 · 번역은 크게, 원문은 작게 표시됩니다")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}
