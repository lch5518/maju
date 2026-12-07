import MaruCore
import SwiftUI

/// 항상 위 자막 창.
/// - 위: 조작 줄. 메인 창 툴바와 같은 모양으로 유리 묶음(상태 · 글자 크기와 메인 창 · 시작/정지)이 떠 있습니다.
///   서로 가까운 유리는 한 `GlassEffectContainer` 안에 두고, 유리 위에 유리를 겹치지 않습니다.
/// - 아래: 번역을 읽는 면. 어떤 화면 위에 떠 있어도 대비가 유지되도록 불투명한 텍스트 바탕입니다.
/// 최근 자막 2개, 최신이 아래. 이전 자막은 글자색만 보조색으로 바꾸고 흐리게 하지 않습니다.
struct OverlayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = Array(model.session.store.captions.suffix(2))
        let scale = model.overlayScale
        let tSize = CaptionMetrics.overlayTranslationSize(scale: scale)
        let sSize = CaptionMetrics.overlaySourceSize(scale: scale)
        VStack(alignment: .leading, spacing: 8) {
            OverlayControls()
            Group {
                if recent.isEmpty {
                    Text(model.isRunning ? "듣고 있습니다" : "통역을 시작하면 여기에 번역이 크게 표시됩니다 (⌘↩)")
                        .font(.system(size: max(17, 22 * scale), weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 22)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                    }
                    .scrollIndicators(.automatic)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.readingSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        }
        .padding(8)
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 180, maxHeight: .infinity, alignment: .topLeading)
        // 늘 떠 있는 보조 창(HUD)이라 다른 앱을 쓰는 동안에도 조작을 활성 모양으로 그립니다.
        .environment(\.controlActiveState, .active)
        .onAppear { model.overlayOpen = true }
        .onDisappear { model.overlayOpen = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("항상 위 자막 창")
    }
}

/// 자막 창 조작: 상태·방향·범위, 글자 크기, 메인 창, 시작/정지. 마우스를 올리지 않아도 늘 보입니다.
private struct OverlayControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = model.session
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(s.phase == .running ? Theme.live : Theme.textSecondary.opacity(0.6))
                        .accessibilityHidden(true)
                    Text(SessionStatus.title(s.phase, demo: model.isDemo))
                        .fontWeight(.semibold)
                        .fixedSize()
                    Text("· \(DirectionChoice.title(s.direction)) · \(model.scope.title)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .glassSurface(in: Capsule())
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
                .padding(.horizontal, 4)
                .frame(height: 30)
                .glassSurface(in: Capsule())

                StartStopButton(placement: .floating)
            }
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
