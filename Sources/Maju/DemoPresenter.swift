import AppKit
import MajuCore
import SwiftUI

/// `--ui-demo` 시작 동작: 요청한 창(자막 창, 메뉴 막대 창 미리보기, 설정)을 열고, 원하면 합성 통역을 시작합니다.
/// 실제 앱(데모 아님)에서는 아무것도 하지 않습니다.
struct DemoPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @MainActor private static var presented = false
    @MainActor private static var menuPreview: NSWindow?
    @MainActor private static var backdrop: NSWindow?
    static let menuPreviewTitle = "메뉴 막대 창 (데모 미리보기)"
    static let menuPreviewTitleEn = "Menu Bar Window (Demo Preview)"

    static func menuPreviewTitle(for language: AppLanguage) -> String {
        language == .en ? menuPreviewTitleEn : menuPreviewTitle
    }

    static func isMenuPreviewTitle(_ title: String) -> Bool {
        title == menuPreviewTitle || title == menuPreviewTitleEn
    }

    func body(content: Content) -> some View {
        content.task {
            guard let demo = model.options.demo, !Self.presented else { return }
            Self.presented = true
            if let size = demo.mainSize {
                // 창이 붙고 툴바가 자리를 잡을 때까지 몇 번 확인하며 맞춥니다.
                for _ in 0..<12 {
                    if Self.applyMainSize(size) { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            if demo.openOverlay {
                openWindow(id: WindowID.captions)
                if demo.backdrop {
                    try? await Task.sleep(for: .milliseconds(600))
                    Self.showBackdrop()
                }
            }
            if let size = demo.overlayResize { Task { await Self.resizeOverlayWhenShown(size) } }
            if demo.openMenuPreview { Self.showMenuPreview(model: model) }
            if demo.openSettings { openSettings() }
            if demo.autoStart { model.toggle() }
        }
    }

    /// `--demo-size`: 메인 창 내용 크기를 요청한 값으로 맞춥니다. 실행 인자가 여러 개일 때 SwiftUI 기본 크기가
    /// 쓰이지 않는 경우를 실측해서(원인은 AppKit 의 실행 인자 처리로 추정) 창이 열린 뒤 직접 정합니다.
    /// 요청한 크기가 이미 맞으면 true.
    @MainActor
    private static func applyMainSize(_ size: CGSize) -> Bool {
        let window = MainWindow.window
        guard let window, window.isVisible else { return false }
        if window.contentLayoutRect.size == size || window.contentRect(forFrameRect: window.frame).size == size { return true }
        window.setContentSize(size)
        window.center()
        return false
    }

    /// `--demo-overlay-resize`: 자막 창이 (어떤 경로로든) 처음 보이면 실제 창의 크기를 한 번 바꿉니다(왼쪽 위 고정).
    /// 창이 보내는 크기 변경 알림으로 위치·크기 저장(`OverlayFrameRecorder`)까지 그대로 거칩니다. 30초 안에 안 열리면 그만둡니다.
    @MainActor
    private static func resizeOverlayWhenShown(_ size: CGSize) async {
        for _ in 0..<300 {
            if let window = CaptionWindow.window, window.isVisible {
                try? await Task.sleep(for: .milliseconds(500))
                var frame = window.frame
                frame.origin.y += frame.height - size.height
                frame.size = size
                window.setFrame(frame, display: true)
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// 메뉴 막대 창과 같은 뷰(MenuBarView)를 일반 창에 띄웁니다. 데모에서는 메뉴 막대 아이콘을 넣지 않기 때문입니다.
    @MainActor
    private static func showMenuPreview(model: AppModel) {
        let host = NSHostingController(rootView: MenuBarView().demoAccessibility().syncAppLanguage().environment(model))
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentViewController: host)
        window.title = menuPreviewTitle(for: model.language)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: 80, y: 120))
        window.orderFront(nil)
        menuPreview = window
    }
}

extension DemoPresenter {
    /// 자막 창 바로 뒤(일반 창 높이)에 여러 밝기의 배경을 둡니다. 화면 영역을 찍어 유리 효과를 실제 배경 위에서 봅니다.
    @MainActor
    static func showBackdrop() {
        guard let overlay = CaptionWindow.window ?? NSApp.windows.first(where: { $0.title == "자막" || $0.title == "Captions" }) else { return }
        let frame = overlay.frame.insetBy(dx: -56, dy: -48)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: DemoBackdrop())
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        // 메인 창보다 위, 자막 창 바로 아래.
        window.level = overlay.level
        window.order(.below, relativeTo: overlay.windowNumber)
        backdrop = window
    }
}

/// 유리 검수용 배경: 흰 문서(검은 글줄) · 색 그라데이션과 원 · 거의 검은 면(밝은 글줄).
private struct DemoBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width / 3
            HStack(spacing: 0) {
                lines(color: Color(white: 0.15)).background(Color.white).frame(width: w)
                ZStack {
                    LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.2), Color(red: 0.86, green: 0.2, blue: 0.45),
                                            Color(red: 0.35, green: 0.25, blue: 0.85)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(Color.yellow.opacity(0.8)).frame(width: w * 0.5).offset(x: -w * 0.2, y: -geo.size.height * 0.2)
                    Circle().fill(Color.cyan.opacity(0.7)).frame(width: w * 0.4).offset(x: w * 0.25, y: geo.size.height * 0.25)
                }
                .frame(width: w)
                lines(color: Color(white: 0.85)).background(Color(white: 0.07)).frame(width: w)
            }
        }
    }

    private func lines(color: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<14, id: \.self) { i in
                Capsule().fill(color.opacity(i % 4 == 0 ? 0.9 : 0.55))
                    .frame(width: CGFloat(140 + (i * 53) % 160), height: i % 4 == 0 ? 12 : 7)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// `--demo-reduce-transparency` / `--demo-increase-contrast`: 이 데모 프로세스의 SwiftUI 환경에서만
/// "투명도 줄이기" / "대비 높이기"를 켭니다. 시스템 손쉬운 사용 설정은 읽기만 하고 바꾸지 않습니다.
/// 실제 앱(데모 아님)에서는 아무것도 바꾸지 않습니다.
struct DemoAccessibility: ViewModifier {
    func body(content: Content) -> some View {
        if let demo = LaunchOptions.current.demo, demo.reduceTransparency || demo.increaseContrast {
            content
                .transformEnvironment(\._accessibilityReduceTransparency) { if demo.reduceTransparency { $0 = true } }
                .transformEnvironment(\._colorSchemeContrast) { if demo.increaseContrast { $0 = .increased } }
        } else {
            content
        }
    }
}

extension View {
    func demoPresenter() -> some View { modifier(DemoPresenter()) }
    func demoAccessibility() -> some View { modifier(DemoAccessibility()) }
}
