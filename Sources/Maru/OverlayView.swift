import MaruCore
import SwiftUI

/// 항상 위 자막 창: 최근 자막 2개, 번역은 크게 원문은 작게.
struct OverlayView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var hovering = false

    var body: some View {
        let recent = Array(model.session.store.captions.suffix(2))
        let scale = model.overlayScale
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.isRunning ? Theme.live : Color.white.opacity(0.35))
                    .frame(width: 8, height: 8)
                Text("\(model.scope.badge) \(model.scope.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Text(model.session.direction.shortLabel)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                if hovering {
                    controls
                }
            }
            if recent.isEmpty {
                Text(model.isRunning ? "듣고 있습니다…" : "⌘↩ 또는 메뉴 막대에서 통역을 시작하세요")
                    .font(.system(size: 20 * scale, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(recent) { caption in
                    CaptionRow(caption: caption,
                               translationSize: 30 * scale,
                               sourceSize: 15 * scale,
                               onDark: true)
                        .opacity(caption.id == recent.last?.id ? 1 : 0.6)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .frame(minWidth: 420, maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.1)))
        .environment(\.colorScheme, .dark)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button { model.overlayScale = max(0.7, model.overlayScale - 0.1) } label: {
                Image(systemName: "textformat.size.smaller")
            }
            .help("글자 작게")
            Button { model.overlayScale = min(1.8, model.overlayScale + 0.1) } label: {
                Image(systemName: "textformat.size.larger")
            }
            .help("글자 크게")
            Button { model.toggle() } label: {
                Image(systemName: model.isRunning ? "stop.fill" : "mic.fill")
            }
            .help(model.isRunning ? "정지" : "시작")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.white.opacity(0.8))
    }
}
