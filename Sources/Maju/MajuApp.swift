import AppKit
import LocalKit
import MajuCore
import SwiftUI

@main
enum MajuMain {
    static func main() {
        if CommandLine.arguments.contains("--self-check") {
            SelfCheck.runAndExit()
        }
        if LaunchOptions.current.isDemo {
            // 데모는 장면마다 요청한 크기·창으로 새로 시작합니다. 강제 종료한 이전 데모의 창 상태가 복원되어
            // 메인 창이 열리지 않거나 크기가 무시되는 경우를 실측했습니다. 등록 도메인이라 디스크에 쓰지 않습니다.
            UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        } else if Bundle.main.bundleIdentifier == LegacyMigration.bundleID {
            // 이전 이름 '마루'의 설정·모델·Gemini 키를 앱 모델이 읽기 전에 한 번 옮깁니다.
            LegacyMigration.runForApp()
        }
        MajuApp.main()
    }
}

struct MajuApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    /// 앱 프로세스에 하나. 전역 단축키 등록·해제를 앱 생명 주기에 묶으려고 AppDelegate 가 소유합니다.
    private var model: AppModel { delegate.model }

    private static let demo = LaunchOptions.current.demo

    var body: some Scene {
        Window("Maju", id: WindowID.main) {
            MainView()
                .demoPresenter()
                .demoAccessibility()
                .syncAppLanguage()
                .environment(model)
                .frame(minWidth: 520, minHeight: 460)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(Self.demo?.mainSize ?? CGSize(width: 980, height: 720))
        .defaultLaunchBehavior(.presented)
        .commands { MajuCommands(model: model) }

        // 항상 위에 떠 있는 자막 창. 마지막 위치·크기로 다시 열립니다(OverlayFrame). 앱을 시작할 때 저절로 열리지는 않습니다.
        Window(L("자막", "Captions", lang: model.language), id: WindowID.captions) {
            OverlayView()
                .background(OverlayFrameRecorder())
                .demoAccessibility()
                .syncAppLanguage()
                .environment(model)
        }
        .windowLevel(.floating)
        .windowStyle(.plain)
        .windowResizability(.contentMinSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(Self.demo?.overlaySize ?? OverlayFrame.defaultSize)
        .defaultWindowPlacement { _, context in
            // 창을 만드는 주 스레드에서 부릅니다.
            let frame = MainActor.assumeIsolated {
                OverlayFrame.placement(display: context.defaultDisplay.visibleRect,
                                       defaultSize: Self.demo?.overlaySize ?? OverlayFrame.defaultSize)
            }
            return WindowPlacement(frame.origin, size: frame.size)
        }
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .background(SettingsWindowReader())
                .demoAccessibility()
                .syncAppLanguage()
                .environment(model)
        }
    }
}

enum WindowID {
    static let main = "main"
    static let captions = "captions"
}

/// Dock 아이콘 재열기(reopen) 시 메인 창을 열어야 하는지 판단하는 순수 규칙.
enum MainWindowReopen {
    /// 메인 창이 없거나 닫혀 있거나 최소화되어 있으면(자막 창만 떠 있어도) 메인 창을 엽니다.
    static func shouldRevealMain(mainWindowExists: Bool,
                                 mainWindowVisible: Bool,
                                 mainWindowMiniaturized: Bool,
                                 hasVisibleWindows: Bool) -> Bool {
        !mainWindowExists || !mainWindowVisible || mainWindowMiniaturized || !hasVisibleWindows
    }
}

/// 메인 창을 열거나 앞으로 가져옵니다 (Dock 아이콘 클릭, 메뉴 막대 창, 자막 창에서 공통 사용).
@MainActor
enum MainWindow {
    static var window: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true }
            ?? NSApp.windows.first { ($0.title == "Maju" || $0.title.hasPrefix("마주 통역")) && $0.level == .normal }
    }

    static var needsReveal: Bool {
        let current = window
        return MainWindowReopen.shouldRevealMain(
            mainWindowExists: current != nil,
            mainWindowVisible: current?.isVisible ?? false,
            mainWindowMiniaturized: current?.isMiniaturized ?? false,
            hasVisibleWindows: current?.isVisible ?? false
        )
    }

    static func show(using openWindow: OpenWindowAction?, activateBundle: Bool = false) {
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate()
        if let window, window.isVisible {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            if activateBundle { ensureBundleActivated(window: window) }
            return
        }
        if let window, window.isMiniaturized {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            if activateBundle { ensureBundleActivated(window: window) }
            return
        }
        if let openWindow {
            openWindow(id: WindowID.main)
        } else if let window {
            window.makeKeyAndOrderFront(nil)
        }
        // SwiftUI openWindow 가 다음 런루프에 창을 만들거나 복원하는 경우에도 앞으로 가져옵니다.
        DispatchQueue.main.async {
            if NSApp.isHidden { NSApp.unhide(nil) }
            NSApp.activate()
            if let window = Self.window {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
                if activateBundle { ensureBundleActivated(window: window) }
            }
        }
    }

    private static func ensureBundleActivated(window: NSWindow) {
        guard !NSApp.isActive, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak window] _, error in
            Task { @MainActor [weak window] in
                guard error == nil, let window, window.isVisible, NSApp.isActive else { return }
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}

/// 단축키로 시작할 때 자막 창을 보이게 한 결과 (검사 기록용).
enum CaptionReveal: String, Sendable {
    case alreadyVisible = "이미 보임(그대로)"
    case restored = "최소화에서 되살림"
    case opened = "열기"
    case openedFromHidden = "가린 마주에서 자막 창만 열기"
}

/// 단축키로 시작할 때 항상 위 자막 창을 보이게 합니다. 마주를 활성화하거나 메인 창을 앞으로 가져오지 않습니다
/// (다른 앱이 앞이면 그 앱이 계속 키 입력을 받음). 이미 보이면 아무것도 하지 않아 위치·크기·초점이 그대로입니다.
@MainActor
enum CaptionWindow {
    static var window: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.captions) == true }
    }

    static func reveal(using openWindow: OpenWindowAction) -> CaptionReveal {
        let captions = window
        let hidden = NSApp.isHidden
        if hidden {
            // ⌘H 로 가린 마주: 창 하나를 앞으로 내면 macOS 가 앱의 창을 모두 되살리므로(실측), 메인 창·설정 창은
            // 미리 내려 가린 채로 둡니다. 메뉴 막대 아이콘 같은 제목 없는 창은 건드리지 않습니다.
            for other in NSApp.windows where other !== captions && other.level == .normal && other.styleMask.contains(.titled) {
                other.orderOut(nil)
            }
        } else if let captions, captions.isMiniaturized {
            captions.deminiaturize(nil)
            return .restored
        } else if let captions, captions.isVisible {
            return .alreadyVisible
        }
        // 마주 안(⌘↩)에서 열면 자막 창이 키 창을 가져가지 않도록 앞의 키 창(메인 창 등)을 되돌립니다.
        let key = NSApp.isActive ? NSApp.keyWindow : nil
        openWindow(id: WindowID.captions)
        if let key { DispatchQueue.main.async { key.makeKey() } }
        return hidden ? .openedFromHidden : .opened
    }

    /// 항상 위 자막 창을 열거나 닫습니다 (전역 단축키 ⌃⇧K · 메뉴 막대 팝업 · 통역 메뉴).
    /// 다른 앱(노션 등)이 앞이어도 마주를 활성화하거나 키 포커스를 빼앗지 않습니다.
    static func toggle(using openWindow: OpenWindowAction, dismissWindow: DismissWindowAction, isOpen: Bool) {
        if isOpen || window?.isVisible == true {
            dismissWindow(id: WindowID.captions)
        } else {
            _ = reveal(using: openWindow)
        }
    }
}

/// 메뉴 명령: 모든 주요 선택을 키보드로 바꿀 수 있습니다.
struct MajuCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        // 메뉴 명령은 창을 모두 닫아도 남아 있으므로 단축키 시작·Dock 재열기·메뉴 막대 팝업 액션을 여기서 연결합니다.
        let _ = model.revealCaptions = { [openWindow] in CaptionWindow.reveal(using: openWindow) }
        let _ = model.revealMain = { [openWindow] in MainWindow.show(using: openWindow) }
        let _ = model.openMainFromMenuBar = { [openWindow] in MainWindow.show(using: openWindow, activateBundle: true) }
        let _ = model.toggleCaptionsWindow = { [openWindow, dismissWindow, model] in
            CaptionWindow.toggle(using: openWindow, dismissWindow: dismissWindow, isOpen: model.overlayOpen)
        }
        let _ = model.openSettingsWindow = { [openSettings] in SettingsWindow.show(using: openSettings) }
        let lang = model.language
        CommandGroup(after: .appInfo) {
            Button(L("업데이트 확인…", "Check for Updates…", lang: lang)) {
                model.settingsTab = .general
                SettingsWindow.show(using: openSettings)
                model.updater.checkForUpdates(userInitiated: true)
            }
            .disabled(model.updater.state.isBusy)
        }
        CommandMenu(L("통역", "Interpret", lang: lang)) {
            Button(model.isRunning
                   ? L("통역 정지", "Stop Interpreting", lang: lang)
                   : L("통역 시작", "Start Interpreting", lang: lang)) {
                let event = NSApp.currentEvent
                model.toggleFromCommand(isRepeat: event?.type == .keyDown && event?.isARepeat == true)
            }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.session.phase == .stopping)
            // 전역 단축키 안내 (누를 수 없음). 바꾸기·끄기는 설정 › 단축키.
            let _ = model.shortcut.layoutRevision
            Button(ShortcutText.commandMenuItem(model.shortcut.status, lang: lang)) {}
                .disabled(true)
            Divider()
            Section(L("방향", "Direction", lang: lang)) {
                directionItem(.auto, key: "1", lang: lang)
                directionItem(.enToKo, key: "2", lang: lang)
                directionItem(.koToEn, key: "3", lang: lang)
                Button(L("언어 자리 바꾸기", "Swap Languages", lang: lang)) { model.swapLanguages() }
            }
            Divider()
            Section(L("처리 엔진", "Engine", lang: lang)) {
                ForEach(ProcessingMode.allCases) { m in
                    Toggle(EngineChoice.title(m, lang: lang), isOn: Binding(get: { model.session.mode == m },
                                                                            set: { if $0 { model.setMode(m) } }))
                }
            }
            if model.session.mode == .local {
                Section(L("로컬 모델", "Local Model", lang: lang)) {
                    ForEach(LocalModel.allCases, id: \.self) { m in
                        Toggle(LocalModelChoice.menuLabel(m, installed: model.modelStates[m] == .installed, lang: lang),
                               isOn: Binding(get: { model.localModel == m },
                                             set: { if $0 { model.localModel = m } }))
                    }
                }
            }
            Toggle(L("Gemini 교정", "Gemini Correction", lang: lang),
                   isOn: Binding(get: { model.session.decisionEnabled },
                                 set: { model.setDecision($0) }))
                .disabled(!model.hasKey)
            Divider()
            let _ = model.captionsShortcut.layoutRevision
            let captionsTitle = model.overlayOpen
                ? L("자막 창 닫기", "Close Caption Window", lang: lang)
                : L("자막 창 보기", "Show Caption Window", lang: lang)
            Button(ShortcutText.captionsShortcutSymbol(model.captionsShortcut).map { "\(captionsTitle) (\($0))" } ?? captionsTitle) {
                CaptionWindow.toggle(using: openWindow, dismissWindow: dismissWindow, isOpen: model.overlayOpen)
            }
            Button(L("자막 지우기", "Clear Captions", lang: lang)) { model.clearCaptions() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(model.session.store.captions.isEmpty)
        }
        CommandGroup(after: .toolbar) {
            Button(L("자막 글자 크게", "Larger Captions", lang: lang)) { model.adjustCaptionScale(by: 1) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(model.captionScale >= AppModel.scaleRange.upperBound)
            Button(L("자막 글자 작게", "Smaller Captions", lang: lang)) { model.adjustCaptionScale(by: -1) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(model.captionScale <= AppModel.scaleRange.lowerBound)
            Button(L("자막 글자 기본 크기", "Reset Caption Size", lang: lang)) { model.captionScale = 1 }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button(L("자막 창 글자 크게", "Larger Overlay Captions", lang: lang)) { model.adjustOverlayScale(by: 1) }
                .keyboardShortcut("+", modifiers: [.command, .option])
                .disabled(model.overlayScale >= AppModel.scaleRange.upperBound)
            Button(L("자막 창 글자 작게", "Smaller Overlay Captions", lang: lang)) { model.adjustOverlayScale(by: -1) }
                .keyboardShortcut("-", modifiers: [.command, .option])
                .disabled(model.overlayScale <= AppModel.scaleRange.lowerBound)
            Divider()
        }
    }

    private func directionItem(_ d: Direction, key: KeyEquivalent, lang: AppLanguage) -> some View {
        let pair = model.languagePair
        let title: String = if d == .auto {
            L("자동 감지 (\(Lang.displayName(pair.first, lang: lang)) ↔ \(Lang.displayName(pair.second, lang: lang)))",
              "Auto-detect (\(Lang.displayName(pair.first, lang: lang)) ↔ \(Lang.displayName(pair.second, lang: lang)))",
              lang: lang)
        } else {
            DirectionChoice.title(d, lang: lang, pair: pair)
        }
        return Toggle(title, isOn: Binding(get: { model.session.direction == d },
                                           set: { if $0 { model.setDirection(d) } }))
            .keyboardShortcut(key, modifiers: .command)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 앱 프로세스의 모델. 테스트는 AppDelegate 를 만들지 않으므로 전역 단축키를 등록하지 않습니다.
    let model = AppModel()
    /// 상단 메뉴 막대 아이콘과 팝업 창 (데모에서는 만들지 않음).
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` 처럼 번들 없이 실행해도 일반 앱처럼 보이게 합니다.
        if Bundle.main.bundleIdentifier == nil {
            NSApp.setActivationPolicy(.regular)
        }
        // 전역 단축키: 창이 모두 닫혀도 앱이 실행 중인 동안 등록해 둡니다 (격리 데모는 등록하지 않음).
        model.shortcut.activate()
        model.captionsShortcut.activate()
        if let demo = LaunchOptions.current.demo {
            // 데모는 다른 앱의 포커스를 빼앗지 않고, 요청한 모양만 이 프로세스에 적용합니다.
            switch demo.appearance {
            case .light: NSApp.appearance = NSAppearance(named: .aqua)
            case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
            case .system: break
            }
            if demo.activate { Self.activateForScreenshot() }
            return
        }
        statusBar = StatusBarController(model: model)
        model.updater.checkAutomaticallyIfNeeded()
        NSApp.activate()
        // 이전 종료 때 메인 창을 닫아 두어 macOS 상태 복원이 빈 상태로 띄운 경우에도 메인 창을 엽니다.
        DispatchQueue.main.async { [weak self] in
            guard let self, MainWindow.needsReveal else { return }
            self.openMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !LaunchOptions.current.isDemo else { return true }
        let current = MainWindow.window
        if MainWindowReopen.shouldRevealMain(
            mainWindowExists: current != nil,
            mainWindowVisible: current?.isVisible ?? false,
            mainWindowMiniaturized: current?.isMiniaturized ?? false,
            hasVisibleWindows: flag
        ) {
            openMainWindow()
            return false
        }
        return true
    }

    private func openMainWindow() {
        if let revealMain = model.revealMain {
            revealMain()
        } else {
            MainWindow.show(using: nil)
        }
    }

    /// 스크린샷용 활성화. 셸에서 바로 실행한 프로세스는 `activate()` 요청이 거절될 수 있어 예전 방식도 함께 씁니다.
    @MainActor
    static func activateForScreenshot() {
        NSApp.activate()
        if !NSApp.isActive {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            // 검수하는 창을 활성 창으로: 메뉴 막대 창 미리보기 > 설정 > 메인 창 (자막 창은 실제로도 보통 비활성).
            let demo = LaunchOptions.current.demo
            if demo?.openMenuPreview == true {
                NSApp.windows.first { DemoPresenter.isMenuPreviewTitle($0.title) }?.makeKeyAndOrderFront(nil)
            } else if demo?.openSettings == true {
                NSApp.windows.first { $0.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true }?
                    .makeKeyAndOrderFront(nil)
            } else {
                MainWindow.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // 메뉴 막대에서 계속 제어 (전역 단축키도 계속 동작)
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBar?.shutdown()
        model.shortcut.shutdown()
        model.captionsShortcut.shutdown()
        CarbonHotKeyRegistrar.shared.removeAll()
    }
}
