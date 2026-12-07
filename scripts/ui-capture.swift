// 격리 데모 프로세스 하나의 창만 화면에서처럼 겹쳐 찍습니다 (ScreenCaptureKit, 그 프로세스의 창만 포함).
// 다른 앱의 창, 바탕 화면, 메뉴 막대는 들어가지 않습니다. 창 위치는 실제 화면 위치 그대로입니다.
// 사용: ui-capture <pid> <x> <y> <너비> <높이> <출력.png>   (좌표는 CGWindowList 와 같은 왼쪽 위 기준 pt)
// scripts/ui-shots.sh 가 자막 창 + 데모 배경 창(--demo-backdrop) 장면에 씁니다.
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

let a = CommandLine.arguments
guard a.count == 7, let pid = pid_t(a[1]), let x = Double(a[2]), let y = Double(a[3]),
      let w = Double(a[4]), let h = Double(a[5]) else {
    FileHandle.standardError.write(Data("사용: ui-capture <pid> <x> <y> <너비> <높이> <출력.png>\n".utf8))
    exit(2)
}
let rect = CGRect(x: x, y: y, width: w, height: h)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("ui-capture: \(message)\n".utf8))
    exit(1)
}

/// 격자로 고른 픽셀들의 가장 작은 알파 값 (0–255).
func minAlpha(_ image: CGImage) -> Int {
    let w = image.width, h = image.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var lowest = 255
    for gy in 0..<16 { for gx in 0..<16 {
        let x = (w - 1) * gx / 15, y = (h - 1) * gy / 15
        lowest = min(lowest, Int(buf[(y * w + x) * 4 + 3]))
    } }
    return lowest
}

// 겹쳐 찍을 창 수(자막 창 + 배경 창). 장면을 막 띄운 직후 화면 정보에 창이 빠져 있는 경우를 실측해서, 모일 때까지 다시 묻습니다.
let expected = Int(ProcessInfo.processInfo.environment["UI_CAPTURE_MIN_WINDOWS"] ?? "") ?? 2

func capture(attempt: Int) {
    SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, error in
        guard let content else { fail(error?.localizedDescription ?? "화면 정보 없음") }
        let windows = content.windows.filter { $0.owningApplication?.processID == pid && $0.isOnScreen }
        if windows.filter({ $0.frame.intersects(rect) }).count < expected {
            guard attempt < 10 else { fail("창이 \(expected)개 모이지 않음") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { capture(attempt: attempt + 1) }
            return
        }
        guard let display = content.displays.first(where: { $0.frame.intersects(rect) }) else { fail("화면 없음") }
        let filter = SCContentFilter(display: display, including: windows)
        let config = SCStreamConfiguration()
        // 화면의 실제 픽셀 배율(Retina 2). 창을 지정한 필터의 pointPixelScale 은 1 로 나와 쓰지 않습니다.
        let mode = CGDisplayCopyDisplayMode(display.displayID)
        let scale = mode.map { CGFloat($0.pixelWidth) / CGFloat($0.width) } ?? 2
        config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.showsCursor = false
        config.captureResolution = .best
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
            guard let image else { fail(error?.localizedDescription ?? "찍지 못함") }
            // 데모 배경 창은 불투명하므로 찍은 영역 전체가 불투명해야 합니다. 창이 나타나거나 사라지는 중(반투명)이면 다시 찍습니다.
            if minAlpha(image) < 250 {
                guard attempt < 10 else { fail("창이 반투명한 채로 남음 (나타나는 중?)") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { capture(attempt: attempt + 1) }
                return
            }
            let url = URL(fileURLWithPath: a[6])
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                fail("파일을 만들 수 없음")
            }
            CGImageDestinationAddImage(dest, image, nil)
            exit(CGImageDestinationFinalize(dest) ? 0 : 1)
        }
    }
}
capture(attempt: 0)
dispatchMain()
