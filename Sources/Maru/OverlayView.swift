import MaruCore
import SwiftUI

/// 항상 위 자막 창. 창 전체가 맑은 Liquid Glass 한 장(`captionGlassSheet`)이라 바탕 화면이 비쳐 보입니다.
/// - 위: 조작 줄(상태 · 글자 크기와 메인 창 · 시작/정지). 유리 위에 유리를 겹치지 않도록 조작은 유리 판 위에 바로 놓습니다.
/// - 아래: 번역을 읽는 면. 따로 바탕을 깔지 않고 같은 유리 판 위에 불투명한 밝은 글자와 얇은 테로 씁니다.
///   맨 위에 이전 번역 한 줄(작게, 보조색)을 고정하고, 그 아래 지금 자막을 크게 씁니다(`OverlayCaptions`).
///   이전 번역 줄은 스크롤 영역 밖에 있어 지금 자막이 길어 줄바꿈되거나 스크롤되어도 가려지지 않습니다.
///   앞 자막의 번역이 아직 끝나지 않았으면 그 자막도 지금 자막 위에 크게(보조색, 번역만) 남습니다.
struct OverlayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = OverlayCaptions.select(model.session.store.captions)
        let scale = model.overlayScale
        let tSize = CaptionMetrics.overlayTranslationSize(scale: scale)
        let sSize = CaptionMetrics.overlaySourceSize(scale: scale)
        VStack(alignment: .leading, spacing: 2) {
            OverlayControls()
            Group {
                if shown.active.isEmpty {
                    OverlayEmptyText(running: model.isRunning, scale: scale)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        if let previous = shown.previous {
                            PreviousTranslationLine(caption: previous,
                                                    size: CaptionMetrics.overlayPreviousSize(scale: scale))
                                .padding(.horizontal, 14)
                                .padding(.top, 8)
                                .layoutPriority(1)
                        }
                        // 최신 자막이 아래. 길어서 넘치면 위로 스크롤해 문장 전체를 볼 수 있고,
                        // 올려 읽는 동안에는 새 자막이 와도 끌어내리지 않습니다.
                        FollowingScrollView(shortContentAtBottom: true) {
                            VStack(alignment: .leading, spacing: max(10, tSize * 0.4)) {
                                ForEach(shown.active) { caption in
                                    let isLatest = caption.id == shown.current?.id
                                    CaptionRow(caption: caption,
                                               translationSize: tSize,
                                               sourceSize: sSize,
                                               speaker: .inline,
                                               recedes: !isLatest,
                                               showsSource: isLatest,
                                               selectable: false)
                                }
                            }
                            .captionHalo()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        .scrollIndicators(.automatic)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 스크롤한 자막이 조작 줄 아래로 넘어 그려지지 않게 읽는 영역 안으로 자릅니다.
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(8)
        .captionGlassSheet(in: RoundedRectangle(cornerRadius: 24, style: .continuous), transparency: model.overlayTransparency)
        // 창 끌기: 자막 글자·이전 번역 줄·상태 문구·빈 곳 어디를 잡아도 창이 움직입니다(창 서버가 끄는 macOS 기본 창 이동).
        // 버튼·교정 링크·"최신 자막으로" 같은 자식 컨트롤의 누름이 먼저이고, 오른쪽 클릭 메뉴·스크롤은 끌기가 아닙니다.
        // 자막 창은 보통 비활성 창이라, 첫 누름으로 바로 끌리도록 창 활성화 누름도 받습니다.
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 180, maxHeight: .infinity, alignment: .topLeading)
        // 늘 떠 있는 보조 창(HUD)이라 다른 앱을 쓰는 동안에도 조작을 활성 모양으로 그립니다.
        .environment(\.controlActiveState, .active)
        .onAppear { model.overlayOpen = true }
        .onDisappear { model.overlayOpen = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("항상 위 자막 창")
    }
}

/// 자막 창의 이전 번역 한 줄 (테스트 가능한 순수 값).
struct PreviousTranslationPresentation: Equatable {
    /// 말한 쪽: "영어" / "한국어"
    let speaker: String
    /// 끝난 번역 (교정이 적용되었으면 교정 뒤 번역).
    let translation: String
    let accessibilityLabel: String

    init(_ c: Caption) {
        speaker = Lang.displayName(c.sourceLanguage)
        translation = c.translation.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = ["이전 번역", "\(speaker) → \(Lang.displayName(c.targetLanguage))", translation]
        if c.correctionState == .applied, !c.corrections.isEmpty { parts.append("사전 교정 \(c.corrections.count)건") }
        accessibilityLabel = parts.joined(separator: ", ")
    }
}

/// 이전 번역 한 줄: 말한 쪽 + 번역. 작은 글자·보조색·한 줄(넘치면 끝을 줄임표로)이고 같은 테를 씁니다.
/// 잘린 부분은 마우스를 올리면 도움말로, VoiceOver 로는 전체 문장으로 읽힙니다. 오른쪽 클릭으로 복사할 수 있습니다.
struct PreviousTranslationLine: View {
    let caption: Caption
    let size: CGFloat
    @Environment(\.captionInk) private var ink

    var body: some View {
        let p = PreviousTranslationPresentation(caption)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(p.speaker)
                .font(.system(size: CaptionMetrics.labelSize(source: size), weight: .semibold))
                .fixedSize()
            Text(p.translation)
                .font(.system(size: size, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(ink.secondary)
        .captionHalo()
        .fixedSize(horizontal: false, vertical: true)
        .help(p.translation)
        .contextMenu {
            Button("번역 복사") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(p.translation, forType: .string)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(p.accessibilityLabel)
    }
}

private struct OverlayEmptyText: View {
    let running: Bool
    let scale: Double
    @Environment(\.captionInk) private var ink

    var body: some View {
        Text(running ? "듣고 있습니다" : "통역을 시작하면 여기에 번역이 크게 표시됩니다 (⌘↩)")
            .font(.system(size: max(17, 22 * scale), weight: .medium))
            .foregroundStyle(ink.secondary)
            .captionHalo()
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// 자막 창 조작: 상태·방향·범위, 글자 크기, 메인 창, 시작/정지. 마우스를 올리지 않아도 늘 보입니다.
/// 창 전체가 유리 판이라 조작은 따로 유리 알약을 두지 않고 판 위에 바로 놓습니다(유리 위에 유리를 겹치지 않음).
private struct OverlayControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.captionInk) private var ink

    var body: some View {
        let s = model.session
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(s.phase == .running ? Theme.live : ink.secondary)
                    .accessibilityHidden(true)
                Text(SessionStatus.title(s.phase, demo: model.isDemo))
                    .fontWeight(.semibold)
                    .foregroundStyle(ink.text)
                    .fixedSize()
                Text("· \(DirectionChoice.title(s.direction)) · \(model.scope.title)")
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .captionHalo()
            .help(ScopeText.line(model.scope))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel("\(SessionStatus.title(s.phase, demo: model.isDemo)), 방향 \(s.direction.label), 네트워크 범위 \(ScopeText.line(model.scope))")

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                OverlayIconButton(symbol: "textformat.size.smaller", label: "자막 창 글자 작게 (⌥⌘−)") {
                    model.adjustOverlayScale(by: -1)
                }
                .disabled(model.overlayScale <= AppModel.scaleRange.lowerBound)
                OverlayIconButton(symbol: "textformat.size.larger", label: "자막 창 글자 크게 (⌥⌘+)") {
                    model.adjustOverlayScale(by: 1)
                }
                .disabled(model.overlayScale >= AppModel.scaleRange.upperBound)
                OverlayIconButton(symbol: "macwindow", label: "메인 창 보기") {
                    openWindow(id: WindowID.main)
                }
            }
            .foregroundStyle(ink.text)
            .frame(height: 30)
            .captionHalo()

            StartStopButton(placement: .floating)
        }
        .font(.system(size: 13))
    }
}

private struct OverlayIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}
