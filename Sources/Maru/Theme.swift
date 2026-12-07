import AppKit
import MaruCore
import SwiftUI

/// 색 토큰. 가능한 한 시스템 의미 색(라벨, 텍스트 바탕, 강조색, 시스템 빨강·주황)을 그대로 씁니다.
/// 시스템 강조색을 바꾸거나 "대비 높이기"를 켜면 그대로 따라갑니다.
/// 직접 정한 값은 보조 글자 하나입니다: 시스템 `secondaryLabelColor`(밝은 모양에서 검정 50%)는 흰 바탕에서 4.5:1 에 못 미칩니다.
enum Theme {
    /// 번역을 읽는 면. 시스템 텍스트 바탕(밝은 모양 흰색, 어두운 모양 짙은 회색).
    static let readingSurface = Color(nsColor: .textBackgroundColor)
    /// 창 바탕 (유리 효과를 끈 경우의 대체 면).
    static let windowSurface = Color(nsColor: .windowBackgroundColor)
    static let text = Color(nsColor: .labelColor)
    /// 원문·말한 쪽·상태 문구. 시스템 라벨색의 투명도만 낮춘 값이라 모양과 대비 설정을 따라갑니다.
    /// 흰 바탕 6.1:1, 어두운 텍스트 바탕 7.9:1. 대비 높이기에서는 더 진해집니다.
    static let textSecondary = Color(nsColor: NSColor(name: "maruSecondaryText") { appearance in
        let highContrast = appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
                                                       .aqua, .darkAqua])?.rawValue.contains("HighContrast") == true
        return NSColor.labelColor.resolved(in: appearance).withAlphaComponent(highContrast ? 0.82 : 0.62)
    })
    static let separator = Color(nsColor: .separatorColor)
    /// 레벨 미터 바탕 같은 얕은 채움.
    static let fill = Color(nsColor: .quaternaryLabelColor)

    /// 동작(시작 버튼, 레벨 미터, 선택 표시). 사용자가 고른 시스템 강조색.
    static let accent = Color.accentColor
    /// 강조색 글자(교정된 단어, "교정 N건", "인식 중…"). 시스템 링크색은 작은 글자에서도 4.5:1 이상입니다
    /// (흰 바탕 5.3:1, 어두운 텍스트 바탕 5.9:1). 시스템 강조 파랑을 글자에 그대로 쓰면 흰 바탕 4.0:1 입니다.
    static let accentText = Color(nsColor: .linkColor)
    /// 통역 중(녹음 중) 상태와 정지 버튼.
    static let live = Color(nsColor: .systemRed)
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let success = Color(nsColor: .systemGreen)

    /// 범위 기호. 색은 넣지 않고(문장으로 구분) 모양만 다르게 합니다.
    static func scopeSymbol(_ scope: NetworkScope) -> String {
        switch scope {
        case .localOnly: "lock.laptopcomputer"
        case .localWithDecision: "text.badge.checkmark"
        case .live: "waveform.badge.mic"
        case .liveWithDecision: "network"
        }
    }
}

private extension NSColor {
    /// 동적 시스템 색을 주어진 모양에서 고정 색으로 풉니다.
    func resolved(in appearance: NSAppearance) -> NSColor {
        var out = self
        appearance.performAsCurrentDrawingAppearance { out = self.usingColorSpace(.sRGB) ?? self }
        return out
    }
}

/// 창 너비에 따른 배치. 좁으면 줄인 이름을 쓰고, 넓으면 말한 쪽을 왼쪽 여백 열에 둡니다.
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

    /// 말한 쪽 표시("영어", "한국어")와 상태 문구 크기.
    static func labelSize(source: CGFloat) -> CGFloat { max(12, (source * 0.82).rounded()) }

    /// 한글이 답답하지 않도록 줄 간격을 글자 크기에 비례해 둡니다.
    static func lineSpacing(_ size: CGFloat) -> CGFloat { (size * 0.18).rounded() }

    /// 같은 사람이 이어 말한 자막 사이 / 말하는 쪽이 바뀔 때의 간격.
    static func groupSpacing(_ translation: CGFloat) -> CGFloat { max(10, (translation * 0.42).rounded()) }
    static func turnSpacing(_ translation: CGFloat) -> CGFloat { max(22, (translation * 1.05).rounded()) }

    /// 아주 넓은 창에서도 한 줄이 지나치게 길지 않게 하는 읽기 폭(말한 쪽 열 포함).
    static let readingWidth: CGFloat = 1000
    /// 넓은 배치에서 말한 쪽 표시가 들어가는 왼쪽 열.
    static let speakerColumn: CGFloat = 64

    static func overlayTranslationSize(scale: Double) -> CGFloat { (30 * CGFloat(scale)).rounded() }
    static func overlaySourceSize(scale: Double) -> CGFloat { max(13, (15 * CGFloat(scale)).rounded()) }
}

/// 입력 레벨 미터 (저장하지 않음).
struct LevelMeter: View {
    let level: Float
    var active: Bool
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * CGFloat(Self.fraction(level))
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fill)
                Capsule().fill(active ? tint : Theme.textSecondary.opacity(0.4))
                    .frame(width: active ? max(3, w) : 3)
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("입력 레벨")
        .accessibilityValue(active ? "\(Int(Self.fraction(level) * 100))%" : "꺼짐")
    }

    static func fraction(_ level: Float) -> Double { Double(min(1, sqrt(max(0, level)) * 1.6)) }
}

/// Liquid Glass 면. "투명도 줄이기"를 켜면 시스템처럼 불투명한 창 바탕과 얇은 테두리로 바꿉니다.
/// 서로 가까운 유리 면은 한 `GlassEffectContainer` 안에 두고, 유리 위에 유리를 겹치지 않습니다.
struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Theme.windowSurface, in: shape)
                .overlay(shape.stroke(Theme.separator))
        } else {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        }
    }
}

extension View {
    func glassSurface(in shape: some Shape, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive))
    }
}

/// macOS 27 SDK 에서 `@State` 는 SwiftUIMacros 플러그인이 필요한 매크로입니다.
/// Command Line Tools 만으로도 빌드되도록 같은 프로퍼티 래퍼 타입을 별칭으로 직접 사용합니다.
typealias ViewState<Value> = SwiftUI.State<Value>
