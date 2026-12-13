import AppKit
import CoreGraphics

/// 상단 메뉴 막대 전용 '마주' 아이콘 (`Artwork/AppIcon.svg`의 마주 보는 두 말풍선 실루엣).
///
/// - macOS 템플릿 이미지(`isTemplate = true`)로 그려 밝은/어두운 메뉴 막대와 Liquid Glass 바탕에 자동으로 맞춥니다.
/// - 대기: 두 말풍선의 윤곽선(겹치는 렌즈가 보이는 선 기호).
/// - 통역 중: 두 말풍선을 채우고 겹치는 가운데 렌즈만 비워(`evenOdd`) 한눈에 동작 상태를 구분합니다.
enum MenuBarIcon {
    static let size = NSSize(width: 20, height: 18)

    @MainActor private static let idleImage = render(running: false)
    @MainActor private static let runningImage = render(running: true)

    @MainActor
    static func image(running: Bool) -> NSImage {
        running ? runningImage : idleImage
    }

    /// `Artwork/AppIcon.svg`와 같은 `@phosphor-icons/core` `chat-teardrop-fill` 기반 경로 (중심 원점, 반지름 100, AppKit Y-up).
    static func teardropPath() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 100, y: 0))
        // 위쪽 반원: 오른쪽(0) → 위(+π/2) → 왼쪽(π)
        path.addArc(center: .zero, radius: 100, startAngle: 0, endAngle: .pi, clockwise: false)
        // 왼쪽 아래 둥근 꼬리 모서리 (-100, -100, 반지름 16) → 아래쪽 끝(0, -100)
        path.addArc(tangent1End: CGPoint(x: -100, y: -100), tangent2End: CGPoint(x: 0, y: -100), radius: 16)
        path.addLine(to: CGPoint(x: 0, y: -100))
        // 오른쪽 아래 사분원: 아래(-π/2) → 오른쪽(0)
        path.addArc(center: .zero, radius: 100, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        path.closeSubpath()
        return path
    }

    /// `Artwork/AppIcon.svg`의 두 말풍선 배치(540×478 경계, 중심 오프셋 ±100 / ±69, 반지름 170)를 `rect` 안에 맞춥니다.
    static func bubblePaths(in rect: CGRect, inset: CGFloat) -> (CGPath, CGPath) {
        let sourceWidth: CGFloat = 540
        let sourceHeight: CGFloat = 478
        let scale = min((rect.width - inset * 2) / sourceWidth, (rect.height - inset * 2) / sourceHeight)
        let bubbleScale = 1.70 * scale
        let base = teardropPath()

        var leftTransform = CGAffineTransform(translationX: rect.midX - 100 * scale, y: rect.midY + 69 * scale)
            .scaledBy(x: bubbleScale, y: bubbleScale)
        var rightTransform = CGAffineTransform(translationX: rect.midX + 100 * scale, y: rect.midY - 69 * scale)
            .scaledBy(x: -bubbleScale, y: bubbleScale)

        return (base.copy(using: &leftTransform) ?? base, base.copy(using: &rightTransform) ?? base)
    }

    /// 1x·2x·3x 비트맵 표현을 모두 담아 Retina 메뉴 막대에서 선명하게 그려지는 템플릿 `NSImage`를 만듭니다.
    static func render(running: Bool) -> NSImage {
        let image = NSImage(size: size)
        for scale in [1, 2, 3] {
            let pixelsWide = Int(size.width) * scale
            let pixelsHigh = Int(size.height) * scale
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelsWide,
                pixelsHigh: pixelsHigh,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = size

            NSGraphicsContext.saveGraphicsState()
            if let graphics = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = graphics
                draw(in: graphics.cgContext, rect: CGRect(origin: .zero, size: size), running: running)
            }
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        return image
    }

    private static func draw(in ctx: CGContext, rect: CGRect, running: Bool) {
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        let ink = NSColor.black.cgColor
        if running {
            let (left, right) = bubblePaths(in: rect, inset: 0.9)
            let combined = CGMutablePath()
            combined.addPath(left)
            combined.addPath(right)
            ctx.setFillColor(ink)
            ctx.addPath(combined)
            ctx.fillPath(using: .evenOdd)
        } else {
            let (left, right) = bubblePaths(in: rect, inset: 1.15)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.5)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.addPath(left)
            ctx.strokePath()
            ctx.addPath(right)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}
