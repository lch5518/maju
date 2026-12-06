import MaruCore
import SwiftUI

enum Theme {
    /// 차분한 청록 — 통역 중 상태와 주요 동작.
    static let accent = Color(red: 0.05, green: 0.47, blue: 0.47)
    static let live = Color(red: 0.86, green: 0.27, blue: 0.22)
    static let correction = Color(red: 0.80, green: 0.50, blue: 0.05)

    static func scopeTint(_ scope: NetworkScope) -> Color {
        switch scope {
        case .localOnly: Color.green
        case .localWithDecision: Color.teal
        case .live: Color.orange
        case .liveWithDecision: Color.red
        }
    }

    static func scopeSymbol(_ scope: NetworkScope) -> String {
        switch scope {
        case .localOnly: "lock.laptopcomputer"
        case .localWithDecision: "text.badge.checkmark"
        case .live: "waveform.badge.mic"
        case .liveWithDecision: "network"
        }
    }
}

/// 작은 상태 알약.
struct Pill: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

/// 입력 레벨 미터 (저장하지 않음).
struct LevelMeter: View {
    let level: Float
    var active: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * CGFloat(min(1, sqrt(max(0, level)) * 1.6))
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(active ? Theme.accent : Color.secondary.opacity(0.4))
                    .frame(width: active ? max(3, w) : 3)
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
        .frame(height: 5)
        .accessibilityLabel("입력 레벨")
    }
}

/// macOS 27 SDK 에서 `@State` 는 SwiftUIMacros 플러그인이 필요한 매크로입니다.
/// Command Line Tools 만으로도 빌드되도록 같은 프로퍼티 래퍼 타입을 별칭으로 직접 사용합니다.
typealias ViewState<Value> = SwiftUI.State<Value>
