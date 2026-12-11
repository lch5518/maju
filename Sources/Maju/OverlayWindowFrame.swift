import AppKit
import SwiftUI

/// 자막 창 위치·크기 기억. 창 테두리(AppKit 화면 좌표: 주 화면 왼쪽 아래 원점, pt)만 저장합니다.
/// - 열 때(⇧⌘K·툴바·메뉴·단축키로 시작 모두 같은 `openWindow` 경로): SwiftUI 기본 창 배치(`defaultWindowPlacement`)가
///   저장한 테두리를 지금 화면들의 보이는 영역(메뉴 막대·Dock 제외) 안으로 맞춰 씁니다. 앱을 시작할 때 창을 열지는 않습니다.
/// - 옮기거나 크기를 바꾸면 창(`OverlayFrameRecorder`)이 바로 저장합니다. 자막이 바뀌어도 창 크기는 건드리지 않습니다.
enum OverlayFrame {
    /// 저장값이 없을 때 처음 크기: 머리 줄(이전 번역 + 조작) + 지금 번역 한 줄 + 원문, 줄바꿈 한 줄 여유.
    static let defaultSize = CGSize(width: 820, height: 160)
    /// 최소 크기 (`.windowResizability(.contentMinSize)`): 머리 줄 + 지금 번역 한 줄 + 원문 (글자 배율 1).
    static let minSize = CGSize(width: 460, height: 120)
    /// 처음 위치: 보이는 영역 아래 가운데에서 이만큼 위.
    static let bottomMargin: CGFloat = 40
    /// 이보다 큰 좌표·크기의 저장값은 깨진 값으로 보고 버립니다 (여러 화면의 음수 좌표는 정상).
    static let limit: CGFloat = 100_000
    /// `--demo-remember-frame` 검사용 별도 도메인 (실제 앱 도메인 app.maju.Maju 와 섞이지 않음).
    nonisolated static let testStoreName = "app.maju.Maju.uidemo.frame"

    /// "x y 너비 높이"
    static func encode(_ frame: CGRect) -> String {
        [frame.minX, frame.minY, frame.width, frame.height].map { "\(Double($0))" }.joined(separator: " ")
    }

    /// 저장값 읽기. 숫자 넷이 아니거나, 무한·NaN, 크기 1pt 미만, 터무니없이 큰 값이면 nil (처음 배치를 씀).
    static func decode(_ text: String?) -> CGRect? {
        guard let parts = text?.split(separator: " ").map({ Double($0) }), parts.count == 4 else { return nil }
        let v = parts.compactMap { $0 }
        guard v.count == 4, v.allSatisfy({ $0.isFinite && abs($0) <= limit }), v[2] >= 1, v[3] >= 1 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    /// 보이는 영역 아래 가운데.
    static func defaultFrame(size: CGSize, in visible: CGRect) -> CGRect {
        CGRect(x: (visible.midX - size.width / 2).rounded(), y: visible.minY + bottomMargin,
               width: size.width, height: size.height)
    }

    /// 저장한 테두리를 지금 화면 배치에 맞춥니다 (모두 AppKit 좌표).
    /// - 가장 많이 겹치는 화면의 보이는 영역 안으로 옮기고, 그 영역보다 크면 줄입니다 (최소 크기보다 작으면 키움).
    /// - 어느 화면과도 겹치지 않으면(화면 분리·배치 바뀜) 크기만 살려 `fallback` 영역의 처음 위치에 둡니다.
    static func fitted(_ saved: CGRect, screens: [CGRect], fallback: CGRect) -> CGRect {
        func overlap(_ s: CGRect) -> CGFloat {
            let i = s.intersection(saved)
            return i.isNull ? 0 : i.width * i.height
        }
        let best = screens.max { overlap($0) < overlap($1) }
        let onScreen = best.map { overlap($0) > 0 } ?? false
        let area = onScreen ? best! : fallback
        let size = CGSize(width: min(max(saved.width, minSize.width), area.width),
                          height: min(max(saved.height, minSize.height), area.height))
        let origin = onScreen ? saved.origin : defaultFrame(size: size, in: area).origin
        return CGRect(x: min(max(origin.x, area.minX), area.maxX - size.width),
                      y: min(max(origin.y, area.minY), area.maxY - size.height),
                      width: size.width, height: size.height)
    }

    /// 열 때 쓸 테두리 (AppKit 좌표). `display` 는 SwiftUI 가 고른 기본 화면의 보이는 영역(AppKit 좌표).
    static func frame(saved: CGRect?, screens: [CGRect], display: CGRect, defaultSize: CGSize) -> CGRect {
        guard let saved else {
            // 처음 배치도 보이는 영역 안으로 (기본 너비보다 좁은 화면).
            return fitted(defaultFrame(size: defaultSize, in: display), screens: [display], fallback: display)
        }
        return fitted(saved, screens: screens, fallback: display)
    }

    /// 주 화면 높이로 AppKit 좌표(왼쪽 아래 원점) ↔ SwiftUI 창 배치 좌표(왼쪽 위 원점)를 바꿉니다 (서로 역함수).
    static func flipped(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// `defaultWindowPlacement` 에 넘길 테두리: 저장한 테두리(없으면 처음 배치)를 지금 화면에 맞춘 것.
    /// 배치 좌표와 `DisplayProxy.visibleRect` 는 주 화면 왼쪽 위 원점입니다(실측: 위치 (100,100) → 창 서버 (100,100)).
    @MainActor
    static func placement(display: CGRect, defaultSize: CGSize) -> CGRect {
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height ?? display.maxY
        let appKit = frame(saved: Preferences.overlayFrame, screens: screens.map(\.visibleFrame),
                           display: flipped(display, primaryHeight: primaryHeight), defaultSize: defaultSize)
        return flipped(appKit, primaryHeight: primaryHeight)
    }
}

/// 자막 창을 옮기거나 크기를 바꿀 때마다 그 테두리를 저장합니다. 창이 보이는 동안만 저장해서, 창을 만들며 거치는
/// 중간 테두리는 남기지 않습니다. 크기 조절 중에는 끝날 때 한 번 저장합니다. 창 동작에는 관여하지 않습니다.
struct OverlayFrameRecorder: NSViewRepresentable {
    func makeNSView(context: Context) -> RecorderView { RecorderView() }
    func updateNSView(_ nsView: RecorderView, context: Context) {}

    final class RecorderView: NSView {
        /// 누름은 받지 않습니다 (창 끌기·버튼이 그대로 받음).
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(frameChanged(_:)), name: name, object: newWindow)
            }
        }

        @objc private func frameChanged(_ note: Notification) {
            guard let window = note.object as? NSWindow, window.isVisible, !window.inLiveResize else { return }
            Preferences.overlayFrame = window.frame
        }
    }
}
