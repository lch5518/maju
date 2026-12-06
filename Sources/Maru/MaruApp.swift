import AppKit
import MaruCore
import SwiftUI

@main
enum MaruMain {
    static func main() {
        if CommandLine.arguments.contains("--self-check") {
            SelfCheck.runAndExit()
        }
        MaruApp.main()
    }
}

struct MaruApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ViewState private var model = AppModel()

    var body: some Scene {
        Window("마루 통역", id: WindowID.main) {
            MainView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 600)
        }
        .defaultSize(width: 980, height: 720)
        .commands { MaruCommands(model: model) }

        // 항상 위에 떠 있는 자막 창.
        Window("자막", id: WindowID.captions) {
            OverlayView()
                .environment(model)
        }
        .windowLevel(.floating)
        .windowStyle(.plain)
        .windowResizability(.contentMinSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 760, height: 220)
        .defaultWindowPlacement { _, context in
            let screen = context.defaultDisplay.visibleRect
            return WindowPlacement(CGPoint(x: screen.midX - 380, y: screen.maxY - 260))
        }
        .restorationBehavior(.disabled)

        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Image(systemName: model.isRunning ? "waveform.circle.fill" : "waveform.circle")
                .accessibilityLabel(model.isRunning ? "마루 통역 중" : "마루 대기")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

enum WindowID {
    static let main = "main"
    static let captions = "captions"
}

struct MaruCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("통역") {
            Button(model.isRunning ? "정지" : "시작") { model.toggle() }
                .keyboardShortcut(.return, modifiers: .command)
            Divider()
            Button("자막 창 보기") { openWindow(id: WindowID.captions) }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("자막 지우기") { model.session.clearCaptions() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` 처럼 번들 없이 실행해도 일반 앱처럼 보이게 합니다.
        if Bundle.main.bundleIdentifier == nil {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // 메뉴 막대에서 계속 제어
    }
}
