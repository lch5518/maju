import AppKit
import SwiftUI

/// SwiftUI owns the settings scene. Its window title changes with the selected tab.
@MainActor
enum SettingsWindow {
    fileprivate static weak var window: NSWindow?
    private static var requested = false
    private static var requestedScreen: NSScreen?

    static func show(using openSettings: OpenSettingsAction) {
        requested = true
        let keyScreen = NSApp.currentEvent?.type == .keyDown ? NSApp.keyWindow?.screen : nil
        requestedScreen = keyScreen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate()
        if window?.isVisible != true && window?.isMiniaturized != true {
            openSettings()
        }
        focusIfRequested()
    }

    fileprivate static func focusIfRequested() {
        guard requested, let window else { return }
        requested = false
        let screen = requestedScreen
        requestedScreen = nil
        // Order after the originating menu has finished processing the click.
        DispatchQueue.main.async { [weak window] in
            guard let window, Self.window === window else { return }
            if window.isMiniaturized { window.deminiaturize(nil) }
            if let screen, window.screen != screen || !screen.visibleFrame.intersects(window.frame) {
                let area = screen.visibleFrame
                window.setFrameTopLeftPoint(NSPoint(x: max(area.minX, area.midX - window.frame.width / 2),
                                                    y: min(area.maxY, area.midY + window.frame.height / 2)))
            }
            window.makeKeyAndOrderFront(nil)
            if !NSApp.isActive, Bundle.main.bundleURL.pathExtension == "app" {
                // A status-item click can present a window without transferring activation. Ask
                // Launch Services to activate this running bundle after its settings window exists.
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                configuration.allowsRunningApplicationSubstitution = false
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
                    Task { @MainActor [weak window] in
                        guard error == nil, let window, window.isVisible, NSApp.isActive else { return }
                        window.makeKeyAndOrderFront(nil)
                    }
                }
            }
        }
    }
}

struct SettingsWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ nsView: Reader, context: Context) {}

    final class Reader: NSView {
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window, window !== newWindow {
                NotificationCenter.default.removeObserver(self, name: nil, object: window)
                if SettingsWindow.window === window { SettingsWindow.window = nil }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            SettingsWindow.window = window
            if !window.collectionBehavior.contains(.canJoinAllSpaces) {
                window.collectionBehavior.insert(.moveToActiveSpace)
            }
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                center.addObserver(self, selector: #selector(updateLevel), name: name, object: window)
            }
            updateLevel()
            SettingsWindow.focusIfRequested()
        }

        // The caption window floats. Settings only needs to clear it while the user is editing.
        @objc private func updateLevel() {
            guard let window else { return }
            window.level = window.isKeyWindow ? (CaptionWindow.window?.level ?? .normal) : .normal
        }
    }
}
