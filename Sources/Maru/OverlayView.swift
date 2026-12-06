import MaruCore
import SwiftUI

/// 항상 위 자막 창: 위쪽 조작 줄(늘 보임) + 최근 자막 2개. 최신 자막이 아래, 번역은 크게.
/// 이전 자막은 글자색만 보조색으로 바꾸고 흐리게 하지 않습니다(검은 바탕 대비 7:1 이상).
struct OverlayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = Array(model.session.store.captions.suffix(2))
        let scale = model.overlayScale
        let tSize = CaptionMetrics.overlayTranslationSize(scale: scale)
        let sSize = CaptionMetrics.overlaySourceSize(scale: scale)
        VStack(alignment: .leading, spacing: 0) {
            OverlayControls()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1)
            Group {
                if recent.isEmpty {
                    Text(model.isRunning ? "듣고 있습니다" : "통역을 시작하면 여기에 자막이 크게 표시됩니다 (⌘↩)")
                        .font(.system(size: max(17, 22 * scale), weight: .medium))
                        .foregroundStyle(CaptionPalette.overlay.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    // 최신 자막이 아래. 길어서 넘치면 위로 스크롤해 문장 전체를 볼 수 있고,
                    // 올려 읽는 동안에는 새 자막이 와도 끌어내리지 않습니다.
                    FollowingScrollView(shortContentAtBottom: true, buttonFill: .white, buttonForeground: .black) {
                        VStack(alignment: .leading, spacing: max(10, tSize * 0.4)) {
                            ForEach(recent) { caption in
                                let isLatest = caption.id == recent.last?.id
                                CaptionRow(caption: caption,
                                           translationSize: tSize,
                                           sourceSize: sSize,
                                           palette: .overlay,
                                           recedes: !isLatest,
                                           showsSource: isLatest)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                    }
                    .scrollIndicators(.automatic)
                }
            }
            .padding(.horizontal, 22)
        }
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 170, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.08).opacity(0.9), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
        .environment(\.colorScheme, .dark)
        .onAppear { model.overlayOpen = true }
        .onDisappear { model.overlayOpen = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("항상 위 자막 창")
    }
}

/// 자막 창 조작: 상태·방향·범위와 글자 크기, 시작/정지. 마우스를 올리지 않아도 늘 보입니다.
private struct OverlayControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = model.session
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(s.phase == .running ? Color(red: 1, green: 0.42, blue: 0.36) : Color.white.opacity(0.45))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(SessionStateView.title(s.phase, demo: model.isDemo))
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
            }
            .fixedSize()
            Text(DirectionChoice.title(s.direction))
                .foregroundStyle(.white)
                .fixedSize()
                .accessibilityLabel("방향 \(s.direction.label)")
            Text("\(model.scope.badge) \(model.scope.title)")
                .foregroundStyle(Color(white: 0.82))
                .lineLimit(1)
                .help(ScopeText.line(model.scope))
                .accessibilityLabel("네트워크 범위 \(ScopeText.line(model.scope))")
            if model.isDemo {
                Text("데모")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(red: 1, green: 0.85, blue: 0.5))
                    .fixedSize()
            }
            Spacer(minLength: 4)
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
            Button { model.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.isRunning ? "stop.fill" : "mic.fill")
                    Text(model.isRunning ? "정지" : "시작")
                        .fontWeight(.semibold)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
            }
            // 흰 글자 대비 5.6:1(빨강) / 6.8:1(청록).
            .buttonStyle(FilledButtonStyle(fill: Color(nsColor: NSColor(rgb: model.isRunning ? 0xC42B1C : 0x0A6767)),
                                           foreground: .white, radius: 8))
            .disabled(s.phase == .stopping)
            .help("연속 통역 시작/정지 (⌘↩)")
            .accessibilityLabel(model.isRunning ? "통역 정지" : "통역 시작")
        }
        .font(.system(size: 13))
    }
}

private struct OverlayIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(FilledButtonStyle(fill: Color.white.opacity(0.12), foreground: .white, radius: 7))
        .help(label)
        .accessibilityLabel(label)
    }
}
