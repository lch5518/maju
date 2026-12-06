import AppKit
import MaruCore
import SwiftUI

/// 의미 기반 색 토큰. 밝은/어두운 모양을 함께 정의하고, 글자 색은 배경 대비 4.5:1 이상을 지킵니다
/// (대비 계산은 docs/UI-REVIEW.md).
enum Theme {
    // 글자
    static let text = dynamic(light: 0x111114, dark: 0xF5F5F7)
    /// 보조 글자. 시스템 secondaryLabel(반투명 회색)은 흰 바탕에서 4.5:1 에 못 미쳐 직접 정합니다.
    static let textSecondary = dynamic(light: 0x45454B, dark: 0xC5C5CC)

    // 면
    /// 자막을 읽는 면: 밝은 모양은 흰색, 어두운 모양은 거의 검정.
    static let readingSurface = dynamic(light: 0xFFFFFF, dark: 0x151517)
    static let chromeSurface = Color(nsColor: .windowBackgroundColor)
    static let separator = dynamic(light: 0xD4D4DA, dark: 0x3A3A40)
    static let track = dynamic(light: 0xE4E4E9, dark: 0x2A2A2F)

    // 동작과 상태
    static let accent = dynamic(light: 0x0A6767, dark: 0x46CFC3)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x062B29)
    static let live = dynamic(light: 0xC42B1C, dark: 0xFF6B5B)
    static let onLive = dynamic(light: 0xFFFFFF, dark: 0x2B0905)
    static let correction = dynamic(light: 0x8F5200, dark: 0xFFB84D)
    static let warning = dynamic(light: 0x9A4D00, dark: 0xFFB050)
    static let danger = dynamic(light: 0xB3261E, dark: 0xFF7B70)

    // 원문 언어 (말한 사람 쪽). 색만으로 구분하지 않도록 늘 글자 표시와 함께 씁니다.
    static let english = dynamic(light: 0x2457C5, dark: 0x7EA6FF)
    static let korean = dynamic(light: 0x0B7A5C, dark: 0x4FD6AE)

    // 데모·표본 자막 띠
    static let demoSurface = dynamic(light: 0xFFF1CC, dark: 0x3A2E10)
    static let demoText = dynamic(light: 0x4F3500, dark: 0xFFE2A0)

    static func language(_ code: String) -> Color { code == Lang.korean ? korean : english }

    static func scopeTint(_ scope: NetworkScope) -> Color {
        switch scope {
        case .localOnly: dynamic(light: 0x1F7A35, dark: 0x5AD27A)
        case .localWithDecision: dynamic(light: 0x0A6767, dark: 0x46CFC3)
        case .live: dynamic(light: 0xA84B00, dark: 0xFFA24D)
        case .liveWithDecision: dynamic(light: 0xB3261E, dark: 0xFF7B70)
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

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// 창 너비에 따른 배치. 좁으면 줄을 나누고, 넓으면 한 줄로 모읍니다.
enum LayoutClass: Equatable {
    case compact, regular, wide

    static func forWidth(_ width: CGFloat) -> LayoutClass {
        if width < 720 { return .compact }
        if width < 1180 { return .regular }
        return .wide
    }
}

/// 자막 글자 크기. 창 너비에 맞춰 커지고, 사용자 배율(⌘+ / ⌘−)을 곱합니다.
enum CaptionMetrics {
    static func translationSize(width: CGFloat, scale: Double) -> CGFloat {
        let base = min(40, max(22, width * 0.03))
        return (base * CGFloat(scale)).rounded()
    }

    static func sourceSize(translation: CGFloat) -> CGFloat {
        min(24, max(13, (translation * 0.52).rounded()))
    }

    /// 한글이 답답하지 않도록 줄 간격을 글자 크기에 비례해 둡니다.
    static func lineSpacing(_ size: CGFloat) -> CGFloat { (size * 0.18).rounded() }

    /// 아주 넓은 창에서도 한 줄이 지나치게 길지 않게 하는 읽기 폭.
    static let readingWidth: CGFloat = 1040

    static func overlayTranslationSize(scale: Double) -> CGFloat { (32 * CGFloat(scale)).rounded() }
    static func overlaySourceSize(scale: Double) -> CGFloat { max(12, (15 * CGFloat(scale)).rounded()) }
}

/// 입력 레벨 미터 (저장하지 않음).
struct LevelMeter: View {
    let level: Float
    var active: Bool
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * CGFloat(min(1, sqrt(max(0, level)) * 1.6))
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(active ? tint : Theme.textSecondary.opacity(0.35))
                    .frame(width: active ? max(3, w) : 3)
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("입력 레벨")
        .accessibilityValue(active ? "\(Int(min(1, sqrt(max(0, level)) * 1.6) * 100))%" : "꺼짐")
    }
}

/// 공간이 모자라면 다음 줄로 넘기는 가로 배치 (좁은 창에서 컨트롤 묶음용).
struct FlowLayout: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty, needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// macOS 27 SDK 에서 `@State` 는 SwiftUIMacros 플러그인이 필요한 매크로입니다.
/// Command Line Tools 만으로도 빌드되도록 같은 프로퍼티 래퍼 타입을 별칭으로 직접 사용합니다.
typealias ViewState<Value> = SwiftUI.State<Value>
