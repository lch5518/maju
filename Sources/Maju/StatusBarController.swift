import AppKit
import MajuCore
import Observation
import SwiftUI

/// 상단 메뉴 막대 아이콘(`NSStatusItem`)과 팝업 창(`NSPopover`)을 관리합니다.
/// SwiftUI `MenuBarExtra`는 우클릭에 반응하지 않으므로 AppKit `NSStatusItem`으로
/// 좌클릭·우클릭 모두 같은 `MenuBarView` 팝업을 열고 닫습니다.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    /// 메뉴 막대 아이콘이 받아들이는 클릭 종류 (좌클릭 + 우클릭).
    static let acceptedClicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]

    private let model: AppModel
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var outsideClickMonitor: Any?
    private var stopped = false

    init(model: AppModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = MenuBarView(dismissPopover: { [weak self] in
            self?.close()
        })
        .demoAccessibility()
        .syncAppLanguage()
        .environment(model)

        let host = NSHostingController(rootView: rootView)
        // .preferredContentSize triggers a recursive updateViewConstraints exception on macOS 27.3 SDK;
        // .intrinsicContentSize lets NSPopover track MenuBarView's height via Auto Layout safely.
        host.sizingOptions = [.intrinsicContentSize]
        popover.contentViewController = host

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: Self.acceptedClicks)
        }

        updateIcon()
        observeModel()
    }

    func shutdown() {
        stopped = true
        removeOutsideMonitor()
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func close() {
        popover.performClose(nil)
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        if popover.isShown {
            close()
        } else {
            show(from: (sender as? NSView) ?? statusItem.button)
        }
    }

    private func show(from anchor: NSView?) {
        guard let anchor else { return }
        model.refreshModels()
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        installOutsideMonitor()
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let running = model.isRunning
        let lang = model.language
        button.image = MenuBarIcon.image(running: running)
        button.imagePosition = .imageOnly
        button.setAccessibilityTitle("Maju")
        let label = running
            ? L("Maju 통역 중", "Maju Interpreting", lang: lang)
            : L("Maju 대기", "Maju Ready", lang: lang)
        button.setAccessibilityLabel(label)
        button.toolTip = label
    }

    private func observeModel() {
        guard !stopped else { return }
        withObservationTracking {
            _ = model.isRunning
            _ = model.language
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                self.updateIcon()
                self.observeModel()
            }
        }
    }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        removeOutsideMonitor()
    }

    private func installOutsideMonitor() {
        removeOutsideMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.popover.isShown else { return }
                self.close()
            }
        }
    }

    private func removeOutsideMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }
}
