import MaruCore
import SwiftUI

/// 항상 위 자막 창. 창 전체가 맑은 Liquid Glass 한 장(`captionGlassSheet`)이라 바탕 화면이 비쳐 보입니다.
/// - 위: 조작 줄(상태 · 글자 크기와 메인 창 · 시작/정지). 유리 위에 유리를 겹치지 않도록 조작은 유리 판 위에 바로 놓습니다.
/// - 아래: 번역을 읽는 면. 따로 바탕을 깔지 않고 같은 유리 판 위에 불투명한 밝은 글자와 얇은 테로 씁니다.
/// 최근 자막 2개, 최신이 아래. 이전 자막은 글자색만 보조색으로 바꾸고 흐리게 하지 않습니다.
struct OverlayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = Array(model.session.store.captions.suffix(2))
        let scale = model.overlayScale
        let tSize = CaptionMetrics.overlayTranslationSize(scale: scale)
        let sSize = CaptionMetrics.overlaySourceSize(scale: scale)
        VStack(alignment: .leading, spacing: 2) {
            OverlayControls()
            Group {
                if recent.isEmpty {
                    OverlayEmptyText(running: model.isRunning, scale: scale)
                } else {
                    // 최신 자막이 아래. 길어서 넘치면 위로 스크롤해 문장 전체를 볼 수 있고,
                    // 올려 읽는 동안에는 새 자막이 와도 끌어내리지 않습니다.
                    FollowingScrollView(shortContentAtBottom: true) {
                        VStack(alignment: .leading, spacing: max(10, tSize * 0.4)) {
                            ForEach(recent) { caption in
                                let isLatest = caption.id == recent.last?.id
                                CaptionRow(caption: caption,
                                           translationSize: tSize,
                                           sourceSize: sSize,
                                           speaker: .inline,
                                           recedes: !isLatest,
                                           showsSource: isLatest)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 스크롤한 자막이 조작 줄 아래로 넘어 그려지지 않게 읽는 영역 안으로 자릅니다.
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(8)
        .captionGlassSheet(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 180, maxHeight: .infinity, alignment: .topLeading)
        // 늘 떠 있는 보조 창(HUD)이라 다른 앱을 쓰는 동안에도 조작을 활성 모양으로 그립니다.
        .environment(\.controlActiveState, .active)
        .onAppear { model.overlayOpen = true }
        .onDisappear { model.overlayOpen = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("항상 위 자막 창")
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
