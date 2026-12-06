import AppKit
import SwiftUI

/// `--ui-demo` 시작 동작: 요청한 창(자막 창, 메뉴 막대 창 미리보기, 설정)을 열고, 원하면 합성 통역을 시작합니다.
/// 실제 앱(데모 아님)에서는 아무것도 하지 않습니다.
struct DemoPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @MainActor private static var presented = false
    @MainActor private static var menuPreview: NSWindow?

    func body(content: Content) -> some View {
        content.task {
            guard let demo = model.options.demo, !Self.presented else { return }
            Self.presented = true
            if demo.openOverlay { openWindow(id: WindowID.captions) }
            if demo.openMenuPreview { Self.showMenuPreview(model: model) }
            if demo.openSettings { openSettings() }
            if demo.autoStart { model.toggle() }
        }
    }

    /// 메뉴 막대 창과 같은 뷰(MenuBarView)를 일반 창에 띄웁니다. 데모에서는 메뉴 막대 아이콘을 넣지 않기 때문입니다.
    @MainActor
    private static func showMenuPreview(model: AppModel) {
        let host = NSHostingController(rootView: MenuBarView().environment(model))
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.title = "메뉴 막대 창 (데모 미리보기)"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: 80, y: 120))
        window.orderFront(nil)
        menuPreview = window
    }
}

extension View {
    func demoPresenter() -> some View { modifier(DemoPresenter()) }
}
